# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # When the sound program wakes in a game that plays a recording too. The Color has one
          # timer, and a recording's samples have it (Runtime::Clips), so the wakes of the sound
          # driver's timer (Runtime::DriverTimer) come from the display instead: it counts the lines
          # it draws in LY, 154 to a frame, and raises the STAT interrupt as it starts the line LYC
          # names (Pan Docs, "LCD Status Registers"). What a wake does, what it hears and which
          # wakes wait for the pass or the blank are DriverTimer's; only the alarm is here.
          #
          # ### The alarm
          #
          # A wake is due at the start of the first line at or after its moment. Lines are counted
          # from the frame's blank, so line 0 is LY 144, and the next wake's line is kept as a frame
          # and a line of it, stepped on by a wake's whole lines and the part of a line left over.
          # Whether it is due is asked of the frames counted and LY, never of an interrupt having
          # come, so a check made late loses nothing: the wake is late and the ones after it are on
          # their moments. A wake frames away is one whose frame has not come when its line does.
          #
          # ### Sharing the display's interrupt
          #
          # There is one LYC and one STAT interrupt. A status bar that covers sprites wants the line
          # before its top, so LYC is set to whichever of its line and the wake's comes first. A
          # screen with bent rows has the interrupt as every drawn line ends already, and LYC
          # matching a line would hold the interrupt's request up through that line and stop the
          # next one being raised (Pan Docs, "STAT", on the shared interrupt line): so there, a wake
          # due on a drawn line is found by the bend's own interrupt, and LYC is used in the blank
          # alone.
          #
          # ### What holds a wake off
          #
          # A wake lets the recording's samples in while it runs, so it must not start inside the
          # sample interrupt, which shows as that interrupt switched off while a bent row's is let
          # in, or inside code that has let the samples in over a half-made change to the player.
          # That code sets BUSY, and the check is made again when it clears.
          #
          # ### The recording's frames
          #
          # The interpreter moves a recording on at each blank, ahead of every wake of the frame
          # that blank starts (Runtime::Clips, rt_clip_frame). Here the wakes are not held to the
          # blank: one can play before its frame's recording has moved on, or after the next one's.
          # So the blank's interrupt only counts the frame as owed (CLIP_OWED), and it is moved on
          # just before the first wake of that frame plays (rt_clip_frames_through_wake), where the
          # game plays or stops a recording (rt_clip_frames_at_call), or else as the pass ends.
          module LineWakes
            BUSY = "rt wake busy" # Not nought while no wake may start
            FRAME = "rt wake frame" # 16 bits: the frame the next wake comes due in
            LINE = "rt wake line" # ...the line of that frame, counted from its blank
            SLACK = "rt wake slack" # 32 bits: how far past the wake's moment that line starts, in units
            LOOK_FROM = "rt wake look from" # The least LY a bent row's interrupt asks about the wake at
            BAR_LINE = "rt wake bar line" # One more than the LY a covering status bar wants, nought for none
            CLIP_OWED = "rt clip frames owed" # Blanks whose frame of the recording is not moved on yet

            NO_LINE = 0xFF
            # LY 144 is the first line of the blank, and line 0 here.
            FIRST_BLANK_LINE = 144
            LINES = 154
            BLANK_LINES = LINES - FIRST_BLANK_LINE

            module_function

            def reserve(memory)
              { BUSY => 1, FRAME => 2, LINE => 2, SLACK => 4, LOOK_FROM => 1, BAR_LINE => 1,
                CLIP_OWED => 1 }.each { |name, bytes| memory.reserve(name, bytes) }
            end

            def any?(memory) = memory.reserved?(BUSY)

            def emit(asm, memory, plan)
              memory.in_either_view { emit_start(asm, memory, plan) } # from the screen's interrupt
              emit_check(asm, memory, plan)
              emit_due(asm, memory)
              emit_step(asm, memory, plan)
              memory.in_either_view { emit_arm(asm, memory) } # a wake and the picture both call it
              emit_loops(asm, memory, plan)
              memory.in_sound_view { emit_clip_frames(asm, memory) } # the recording's places are there
              emit_clip_frames_from_game(asm, memory)
            end

            # rt_clip_frames_through_wake: the recording moved on for every blank before the moment
            # of the wake about to play, and no further. A wake exactly on a blank comes before that
            # blank's frame, as the interpreter has it (Reference::SoundProgram#run_wakes_before).
            # E = how many of the newest blanks to leave. Every register is spent.
            def emit_clip_frames(asm, memory)
              owed = memory[CLIP_OWED]
              asm.label("rt_clip_frames_through_wake")
              asm.load(:a, [owed])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:hl, memory[DriverTimer::FRAME]) # the wake's own, until rt_timer_next
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.sub_a([:hl])
              asm.load(:e, :a)
              asm.inc(:hl)
              asm.load(:a, [memory[Frame::FRAMES] + 1])
              asm.sbc_a([:hl])
              asm.jump_relative(:z, "rt_clip_frames_of_wake")
              # One frame ahead of the count: the wake's blank has begun and its interrupt is not
              # taken, so every blank counted is before the wake.
              asm.inc(:a)
              asm.jump_relative(:z, "rt_clip_frames_all")
              asm.ret
              asm.label("rt_clip_frames_of_wake")
              asm.load(:hl, memory[DriverTimer::INTO_FRAME])
              asm.load(:a, [:hli])
              3.times do |byte|
                asm.or_a([:hl])
                asm.inc(:hl) unless byte == 2
              end
              asm.jump_relative(:nz, "rt_clip_frames_leaving")
              asm.inc(:e)
              asm.jump_relative("rt_clip_frames_leaving")
              # rt_clip_frames_all: every blank owed.
              asm.label("rt_clip_frames_all")
              asm.load(:e, 0)
              asm.label("rt_clip_frames_leaving")
              asm.load(:a, [owed])
              asm.cp_a(:e)
              asm.ret(:c)
              asm.ret(:z)
              asm.load(:hl, owed)
              asm.dec([:hl]) # one instruction, so the blank's count cannot come inside it
              asm.push(:de)
              asm.call("rt_clip_frame")
              asm.pop(:de)
              asm.jump_relative("rt_clip_frames_leaving")
            end

            # The same from the game's side. No wake may be playing or start while these run.
            def emit_clip_frames_from_game(asm, memory)
              memory.in_game_view do
                # rt_clip_frames_owed: every blank owed, with wakes held off by the caller.
                SoundBank.emit_routine(asm, "rt_clip_frames_owed", "rt_clip_frames_all")
                asm.ret

                # rt_clip_frames_at_call: before the game plays or stops a recording, every wake
                # already due is played (a line's interrupt can find one a line late) and every
                # blank passed is counted, round again until no blank is left, so both come ahead
                # of the call, as the interpreter has them. It leaves wakes held off (BUSY) from
                # the last look on, with interrupts let in so that a bent row is not late; the
                # call is followed by rt_clip_call_over. Every register but the flags is kept.
                asm.label("rt_clip_frames_at_call")
                asm.push(:af)
                %i[bc de hl].each { |pair| asm.push(pair) }
                asm.label("rt_clip_frames_at_call_due")
                asm.di
                asm.call("rt_wake_check")
                asm.load(:a, 1)
                asm.load([memory[BUSY]], :a)
                asm.load(:a, [memory[CLIP_OWED]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_clip_frames_at_call_done")
                asm.ei
                asm.call("rt_clip_frames_owed")
                asm.xor_a(:a)
                asm.load([memory[BUSY]], :a)
                asm.jump_relative("rt_clip_frames_at_call_due")
                asm.label("rt_clip_frames_at_call_done")
                asm.label("rt_clip_call_moment") # the checked run reads when the call was made here
                asm.ei
                %i[hl de bc].each { |pair| asm.pop(pair) }
                asm.pop(:af)
                asm.ret

                # rt_clip_call_over: wakes let on again, and one that came due meanwhile played.
                asm.label("rt_clip_call_over")
                asm.push(:af)
                asm.xor_a(:a)
                asm.load([memory[BUSY]], :a)
                asm.di
                asm.call("rt_wake_check")
                asm.ei
                asm.pop(:af)
                asm.ret
              end
            end

            # rt_timer_start_unless_on, from the screen's interrupt: the first frame shown is blank
            # 1, and sets the first wake's place.
            def emit_start(asm, memory, plan)
              h = Console::GBCHardware
              clock = plan.clock
              timer = DriverTimer
              from_blank = [clock.first - clock.frame, 0].max
              lines = from_blank.ceildiv(clock.line)
              asm.label("rt_timer_start_unless_on")
              asm.load(:a, [memory[timer::ON]])
              asm.and_a(:a)
              asm.ret(:nz)
              asm.inc(:a)
              asm.load([memory[timer::ON]], :a)
              timer.emit_store16(asm, memory[timer::FRAME], 1 + (from_blank / clock.frame))
              timer.emit_store32(asm, memory[timer::INTO_FRAME], from_blank % clock.frame)
              timer.emit_store16(asm, memory[FRAME], 1 + (lines / LINES))
              timer.emit_store16(asm, memory[LINE], lines % LINES)
              timer.emit_store32(asm, memory[SLACK], (lines * clock.line) - from_blank)
              asm.load_high(:a, h::STAT)
              asm.or_a(Picture::STAT_LINE_MATCH)
              asm.load_high(h::STAT, :a)
              asm.call("rt_wake_arm")
              asm.load_high(:a, h::IE)
              asm.or_a(h::INT_STAT)
              asm.load_high(h::IE, :a)
              asm.ret
            end

            # rt_wake_check: every wake that has come due, played or put with the ones that wait
            # (DriverTimer#emit_wake_decided). Called with interrupts held off, from anywhere, and
            # comes back with them held off and every register as it was.
            #
            # A bent row's interrupt has to be taken within a small part of a line, so all of it
            # past setting BUSY runs with the display's interrupt and the recording's let in. BUSY
            # is set first: a row's interrupt that asked too would be interrupted by the next
            # row's before it finished, and so on until the stack ran out. An interrupt that finds
            # BUSY set does not ask, so whether a wake is due is asked again once BUSY is clear,
            # or a wake whose line began in between would wait for the blank.
            def emit_check(asm, memory, plan)
              h = Console::GBCHardware
              busy = memory[BUSY]
              asm.label("rt_wake_check")
              %i[af bc de hl].each { |pair| asm.push(pair) }
              emit_pending_taken(asm)
              SoundBank.around(asm, memory) do
                asm.load(:a, [memory[DriverTimer::ON]])
                asm.and_a(:a)
                asm.jump(:z, "rt_wake_check_out")
                asm.load(:hl, busy)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump(:nz, "rt_wake_check_busy")
                asm.load_high(:a, h::IE)
                asm.and_a(h::INT_TIMER)
                asm.jump(:z, "rt_wake_check_out") # inside a sample's interrupt, which shuts its own out
                asm.inc([:hl])
                DriverTimer.emit_wake_let_in(asm, memory, plan) do
                  asm.jump_relative("rt_wake_check_ask")
                  asm.label("rt_wake_check_next")
                  asm.load(:a, 1)
                  asm.load([busy], :a)
                  asm.label("rt_wake_check_ask")
                  asm.call("rt_wake_due")
                  asm.jump(:c, "rt_wake_check_none")
                  asm.call("rt_wake_step")
                  asm.call("rt_wake_arm")
                  # Between one wake and the next, what came due while the first played is taken,
                  # the blank's above all: held off for a frame, a blank goes uncounted.
                  DriverTimer.emit_waiting_interrupts_taken(asm, let_in_mask(plan))
                  DriverTimer.emit_wake_decided(asm, memory, plan, "rt_wake")
                  asm.ei # a wake played leaves them held off
                  asm.jump("rt_wake_check_clear")
                  # With no wake due, LYC is set on: the line that came can have been a covering
                  # bar's.
                  asm.label("rt_wake_check_none")
                  asm.call("rt_wake_arm")
                  asm.label("rt_wake_check_clear")
                  asm.xor_a(:a)
                  asm.load([busy], :a)
                  asm.label("rt_wake_check_last_look") # the line the checked run takes a call as made on
                  asm.call("rt_wake_due")
                  asm.jump(:nc, "rt_wake_check_next")
                end
                asm.jump_relative("rt_wake_check_out")
                # LYC can still be at the line of a wake that came while another played, with a
                # covering bar's line after it.
                asm.label("rt_wake_check_busy")
                asm.load(:a, [memory[BAR_LINE]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_wake_check_out")
                asm.call("rt_wake_arm")
                asm.label("rt_wake_check_out")
                emit_pending_taken(asm) # a row's interrupt asked for while they were held off
              end
              %i[hl de bc af].each { |pair| asm.pop(pair) }
              asm.ret
            end

            # An interrupt asked for while they were held off, taken now: what runs held off either
            # side of this is then two short stretches and not one long enough to make a bent row
            # late.
            def emit_pending_taken(asm)
              asm.ei
              asm.nop
              asm.di
            end

            # rt_wake_due: no carry where the next wake has come due. The line is LY counted from
            # the blank. LY reads nought through most of the frame's last line as well as its first
            # drawn one, so nought is taken for the last: a wake due on the first drawn line is
            # found on the one after. A blank that has begun and whose interrupt has not been taken
            # yet leaves it the last line of the frame before: a wake of the new frame waits for
            # that interrupt, which counts the frame and moves the recording on to it first.
            def emit_due(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_wake_due")
              asm.load_high(:a, h::LY)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_wake_due_read")
              asm.load(:a, LINES - 1)
              asm.label("rt_wake_due_read")
              asm.sub_a(FIRST_BLANK_LINE)
              asm.jump_relative(:nc, "rt_wake_due_counted")
              asm.add_a(LINES)
              asm.label("rt_wake_due_counted")
              asm.load(:c, :a) # the line, from the blank
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:e, :a)
              asm.load(:a, [memory[Frame::FRAMES] + 1])
              asm.load(:d, :a)
              asm.load_high(:a, h::IF)
              asm.and_a(h::INT_VBLANK)
              asm.jump_relative(:z, "rt_wake_due_frame")
              asm.load(:a, :c)
              asm.cp_a(LINES / 2)
              asm.jump_relative(:nc, "rt_wake_due_frame")
              asm.load(:c, LINES - 1)
              asm.label("rt_wake_due_frame")
              asm.load(:hl, memory[FRAME])
              asm.load(:a, :e)
              asm.sub_a([:hl])
              asm.load(:e, :a)
              asm.inc(:hl)
              asm.load(:a, :d)
              asm.sbc_a([:hl])
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_wake_due_not")
              asm.or_a(:e)
              asm.jump_relative(:nz, "rt_wake_due_yes") # its frame is over
              asm.load(:a, :c)
              asm.load(:hl, memory[LINE])
              asm.cp_a([:hl]) # carry while the line is before the wake's
              asm.ret
              asm.label("rt_wake_due_yes")
              asm.and_a(:a)
              asm.ret
              asm.label("rt_wake_due_not")
              asm.scf
              asm.ret
            end

            # rt_wake_step: the alarm moved on a wake: its whole lines, and one more where the part
            # of a line left over runs past what the last line's start left.
            def emit_step(asm, memory, plan)
              clock = plan.clock
              timer = DriverTimer
              whole, part = clock.wake.divmod(clock.line)
              slack = memory[SLACK]
              line = memory[LINE]
              asm.label("rt_wake_step")
              timer.emit_compare32(asm, slack, part)
              asm.jump_relative(:nc, "rt_wake_step_within")
              timer.emit_add32(asm, slack, clock.line - part)
              asm.load(:de, whole + 1)
              asm.jump_relative("rt_wake_step_lines")
              asm.label("rt_wake_step_within")
              timer.emit_sub32(asm, slack, part)
              asm.load(:de, whole)
              asm.label("rt_wake_step_lines")
              asm.load(:a, [line])
              asm.add_a(:e)
              asm.load(:l, :a)
              asm.load(:a, [line + 1])
              asm.adc_a(:d)
              asm.load(:h, :a)
              asm.label("rt_wake_step_frame") # HL = the line, a frame taken off it while it holds one
              asm.load(:a, :l)
              asm.sub_a(LINES)
              asm.load(:e, :a)
              asm.load(:a, :h)
              asm.sbc_a(0)
              asm.jump_relative(:c, "rt_wake_step_done")
              asm.load(:h, :a)
              asm.load(:l, :e)
              asm.push(:hl)
              asm.load(:hl, memory[FRAME])
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_wake_step_counted")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.label("rt_wake_step_counted")
              asm.pop(:hl)
              asm.jump_relative("rt_wake_step_frame")
              asm.label("rt_wake_step_done")
              asm.load(:a, :l)
              asm.load([line], :a)
              asm.load(:a, :h)
              asm.load([line + 1], :a)
              asm.ret
            end

            # rt_wake_arm: LYC set to the line the display is to interrupt at next, for the wake or
            # for a covering status bar, whichever comes first, and LOOK_FROM to the LY a bent row's
            # interrupt starts asking about the wake at. It keeps nothing in memory on the way, so
            # one let in while another runs sets the same. Every register is spent.
            def emit_arm(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_wake_arm")
              asm.load(:e, h::SCREEN_HEIGHT) # LOOK_FROM: never, until it is a drawn line's
              asm.load(:d, NO_LINE) # the wake's match
              asm.load(:a, [memory[DriverTimer::ON]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_wake_arm_bar")
              asm.load(:a, [memory[LINE]])
              asm.cp_a(BLANK_LINES)
              asm.jump_relative(:nc, "rt_wake_arm_drawn")
              asm.add_a(FIRST_BLANK_LINE)
              asm.load(:d, :a)
              asm.cp_a(FIRST_BLANK_LINE)
              asm.jump_relative(:nz, "rt_wake_arm_bar")
              # On a bent screen not the blank's first line: the last drawn line's interrupt is
              # still asking as that line starts.
              asm.load_high(:a, h::STAT)
              asm.and_a(Picture::STAT_HBLANK)
              asm.jump_relative(:z, "rt_wake_arm_bar")
              asm.inc(:d)
              asm.jump_relative("rt_wake_arm_bar")
              asm.label("rt_wake_arm_drawn")
              asm.sub_a(BLANK_LINES)
              asm.jump_relative(:nz, "rt_wake_arm_not_first")
              asm.inc(:a) # LY nought is the frame's last line too (rt_wake_due)
              asm.label("rt_wake_arm_not_first")
              asm.load(:d, :a)
              # A bent row's interrupt asks from that line on, but not in the frame before the
              # wake's, where the line has gone by already: the blank's interrupt asks again.
              asm.load_high(:a, h::LY)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:nc, "rt_wake_arm_ahead")
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:hl, memory[FRAME])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_wake_arm_behind")
              asm.label("rt_wake_arm_ahead")
              asm.load(:e, :d)
              asm.label("rt_wake_arm_behind")
              asm.load_high(:a, h::STAT)
              asm.and_a(Picture::STAT_HBLANK)
              asm.jump_relative(:z, "rt_wake_arm_bar")
              asm.load(:d, NO_LINE)
              asm.label("rt_wake_arm_bar")
              asm.load(:a, :e)
              asm.load([memory[LOOK_FROM]], :a)
              # A covering bar's line instead, where it comes sooner: each as how many lines on from
              # the next one it is.
              asm.load(:a, [memory[BAR_LINE]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_wake_arm_write")
              asm.dec(:a)
              asm.load(:e, :a)
              # The bar's line can have begun already, with LYC still at a wake's: its sprites go
              # off now, or they would show over the whole bar.
              if memory.reserved?(Picture::BAR_COVERS)
                asm.load_high(:a, h::LY)
                asm.cp_a(:e)
                asm.jump_relative(:c, "rt_wake_arm_bar_ahead")
                asm.cp_a(h::SCREEN_HEIGHT)
                asm.jump_relative(:nc, "rt_wake_arm_bar_ahead")
                %i[bc de hl].each { |pair| asm.push(pair) }
                asm.call("rt_bar_hide_sprites")
                %i[hl de bc].each { |pair| asm.pop(pair) }
                asm.label("rt_wake_arm_bar_ahead")
              end
              # A wake on the line before the bar's waits the one line for it: asked there, it would
              # still be asking as the bar's line began, and the bar's interrupt would not come.
              asm.load(:a, :e)
              asm.dec(:a)
              asm.cp_a(:d)
              asm.jump_relative(:z, "rt_wake_arm_bars")
              asm.load(:a, :d)
              asm.cp_a(NO_LINE)
              asm.jump_relative(:z, "rt_wake_arm_bars")
              asm.call("rt_wake_lines_on")
              asm.load(:b, :a)
              asm.load(:a, :e)
              asm.call("rt_wake_lines_on")
              asm.cp_a(:b)
              asm.jump_relative(:nc, "rt_wake_arm_write")
              asm.label("rt_wake_arm_bars")
              asm.load(:d, :e)
              asm.label("rt_wake_arm_write")
              asm.load(:a, :d)
              asm.load_high(h::LYC, :a)
              asm.ret

              # rt_wake_lines_on: A = an LY, and back how many lines on from the line after this one
              # it is. C and L are spent.
              asm.label("rt_wake_lines_on")
              asm.load(:c, :a)
              asm.load_high(:a, h::LY)
              asm.inc(:a)
              asm.load(:l, :a)
              asm.load(:a, :c)
              asm.sub_a(:l)
              asm.ret(:nc)
              asm.add_a(LINES)
              asm.ret
            end

            # The wakes that waited, played from outside the interrupt. No wake starts by itself
            # while they are counted out, and what came due meanwhile is checked for after.
            def emit_loops(asm, memory, plan)
              timer = DriverTimer
              busy = memory[BUSY]
              memory.in_game_view do
                asm.label("rt_timer_run_waiting")
                asm.di
                asm.load(:a, 1)
                asm.load([busy], :a)
                emit_wakes_played(asm, memory, plan, "rt_timer_run_waiting") do |again, done|
                  asm.load(:hl, memory[timer::WAITING_WAKES])
                  asm.load(:a, [:hl])
                  asm.and_a(:a)
                  asm.jump(:z, done)
                  asm.dec([:hl])
                  again.call
                end
                asm.xor_a(:a)
                asm.load([busy], :a)
                emit_pending_taken(asm)
                asm.call("rt_wake_check")
                asm.reti

                # Checked first, so a wake due before the blank is with the held ones however late
                # its interrupt is.
                asm.label("rt_timer_run_held_for_blank")
                # The wait is over, so the blank that ended the pass is known: what the pass asked
                # for is stamped with it before a held wake is played, or a wake of an earlier
                # blank, in a pass that took several, would hear it (rt_timer_restamp). The check
                # below needs it too, to tell this pass's wakes from the next one's.
                timer.emit_restamp_if_waited_on(asm, memory)
                asm.label("rt_timer_held_play")
                asm.di
                asm.call("rt_wake_check")
                asm.load(:a, 1)
                asm.load([busy], :a)
                emit_wakes_played(asm, memory, plan, "rt_timer_run_held") do |again, done|
                  timer.emit_held_turn(asm, memory, plan, again, done)
                end
                asm.load(:a, 1)
                asm.load([memory[timer::COPIES_DONE]], :a)
                asm.xor_a(:a)
                asm.load([busy], :a)
                emit_pending_taken(asm)
                asm.call("rt_wake_check")
                asm.ret
              end

              # rt_timer_play_now: a wake, with no other starting inside it, the bank of the
              # cartridge it found in view put back after it, and the place of the wake after it.
              asm.label("rt_timer_play_now")
              asm.load(:a, [busy])
              asm.push(:af)
              asm.load(:a, 1)
              asm.load([busy], :a)
              asm.load(:a, [memory[Clips::SHOWN]])
              asm.push(:af)
              asm.call("rt_clip_frames_through_wake")
              asm.call("rt_timer_wake")
              asm.pop(:af)
              asm.select_rom_bank_unnoted
              asm.call("rt_timer_next")
              asm.pop(:af)
              asm.load([busy], :a)
              asm.ret
              # The loops above, which find the game's bank in view.
              SoundBank.emit_routine(asm, "rt_timer_play_held", "rt_timer_play_now")
              timer.emit_next(asm, memory, plan)
            end

            def emit_wakes_played(asm, memory, plan, name)
              top = "#{name}_next"
              done = "#{name}_done"
              play = lambda do
                asm.call("rt_timer_play_held")
                asm.jump(top)
              end
              DriverTimer.emit_wake_let_in(asm, memory, plan) do
                asm.label(top)
                DriverTimer.emit_waiting_interrupts_taken(asm, let_in_mask(plan))
                yield play, done
                asm.label(done)
              end
            end

            # The interrupts let in while a wake runs: the recording's samples, and the display's
            # where a row is bent or a bar covers sprites.
            def let_in_mask(plan)
              h = Console::GBCHardware
              h::INT_TIMER | (plan.uses_line_interrupt ? h::INT_STAT : 0)
            end

            # What +block+ emits with no wake starting while it runs, for code that lets the
            # recording's samples in. BUSY is put back as it was by #emit_let_on. A and the flags
            # are spent.
            def emit_hold_off(asm, memory)
              return unless any?(memory)

              asm.load(:a, [memory[BUSY]])
              asm.push(:af)
              asm.load(:a, 1)
              asm.load([memory[BUSY]], :a)
            end

            def emit_let_on(asm, memory)
              return unless any?(memory)

              asm.pop(:af)
              asm.load([memory[BUSY]], :a)
            end
          end
        end
      end
    end
  end
end
