# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # A request sent at a screen row (`sent_after_rows:`) on the sound program, sent from the screen's
          # own timed interrupt (SoundProgram).
          #
          # ### What the interpreter does
          #
          # A request at a row is stamped that many screen lines after the blank that began its pass
          # (IR::SoundTimeline#row), and the sound program takes it up at the first wake after that moment.
          # So the console must put the request in the sound unit's mailboxes at that line, and not at the
          # blank as a plain request goes.
          #
          # ### The timed interrupt
          #
          # The console can interrupt the processor when the picture reaches a line of the screen: NMITIMEN's
          # bit 5 turns the vertical-line interrupt on and VTIME says which line (fullsnes, "SNES Interrupts"
          # and "SNES Timing H/V Counters"). The interrupt is taken through the IRQ vector, and the
          # processor stops asking for it when TIMEUP is read. A game that sends requests at rows keeps bit
          # 5 on at all times (Frame's INTERRUPT_ON), and says which line by writing VTIME: the earliest
          # held row, or 511 when none is held, a line the picture never reaches.
          #
          # A row is counted from the blank's line, 225, so line 225 is row 0 and line 0 is row 37.
          #
          # ### What is held
          #
          # A request reached before its row is held in a list (HELD), a row and a word each, the earliest
          # row first and requests of one row in the order made: an effect as its number in the order
          # declared, doubled, with bit 15 set, and a song as its number. The list is edited with the
          # interrupt masked (SEI). A request reached at or after its row is sent at once, as one reached
          # in a pass that has outlasted its frame (PASS_FRAME and FRAMES differ): its row has gone, so it is
          # held as row 0 and goes out at the first look. Rows held in a frame that ended are the same:
          # sent at the first look in the next one.
          #
          # ### One command at a time
          #
          # The processor boots with interrupts masked (SEI). A game that sends at rows leaves them
          # so until its first request at a row unmasks them (CLI, as #emit_request ends). A game
          # with no rows unmasks them at power-on, for the controllers' timed interrupt
          # (Frame#emit_auto_read).
          #
          # The timed interrupt writes the mailboxes, as the blank's interrupt and the game's own commands
          # do, so it takes the same rule as theirs (SoundProgram, "One command at a time"): it sends only
          # while BUSY is clear, and holds it as it sends. Where the pass is in the middle of one, the
          # interrupt leaves what is held and asks for the interrupt again a few lines later (DEFER_LINES). The blank's mark
          # that arrives while the timed interrupt sends is left OWED, and sent as the interrupt ends.
          #
          # ### Two requests are not ordered against each other
          #
          # A song asked at a row and one asked plainly in the same pass are two requests; the
          # interpreter takes the later stamp, the plain one's, since a plain request is stamped as
          # its pass ends. A plain song or stop is noted in PLAIN_SONG until the mark that sends it,
          # and a row's song sent in that time starts the sound unit's song but leaves WANTED and
          # PUBLISHED alone, so the mark takes the plain one's place as it does in the interpreter.
          # On the driver's own timer no mark sends the word: the pass's end puts it in the ring for
          # the next blank, and notes that frame in PLAIN_SONG_FRAME, so the plain one stands until
          # the blank has counted a new frame.
          #
          # That word is sent only where it changed, and a plain request for the tune already wanted
          # does not change it, so the sound unit would keep the row's song. ROW_SONG_ASKED is set
          # as a row's song is asked, and a pass that then asks plainly sends its word whether it
          # changed or not.
          #
          # A `now: true` request sends the pass's words as it is asked, which can be while the
          # row's song is still held for its line. So the flag is cleared only where no request is
          # held: the plain request that follows must send its word again, after the row's song.
          # A flag left set costs a plain request's word sent unchanged, which the sound unit hears
          # as nothing new. So does a flag never cleared, which is why no test can tell the two
          # apart.
          module SoundRows
            HELD_COUNT = "rt rows held count" # Bytes of HELD in use
            HELD = "rt rows held"             # A row (0 is the blank's line) and a word, four bytes each
            ROWS_FRAME = "rt rows frame"      # The frame HELD's rows were counted in
            PASS_FRAME = "rt rows pass frame" # The frame the pass began in
            NOW = "rt rows now"               # The row the picture is on, worked out
            NEW = "rt rows new"               # The row of the request being held
            SONG = "rt rows song"             # A word the song being sent is worked in
            DEFERRED = "rt rows deferred"     # Times the interrupt found the mailboxes held and put the send off a line
            PLAIN_SONG = "rt rows plain song" # Song requests (play, stop) the pass made and no mark has sent; nought for none
            PLAIN_SONG_FRAME = "rt rows plain song frame" # One past the frame they were queued in; nought for none
            ROW_SONG_ASKED = "rt rows row song asked" # A row's song asked, until a plain word goes with none held

            # The most requests held at once, or the places of the game that ask at a row where they are more.
            # One more stops the game, saying so (CartridgeFaults::SOUND_ROWS_FULL): sent early, it would sound at a
            # moment the game did not ask for, with nothing to say why.
            MOST = 8

            # How many lines the interrupt puts a send off by where the mailboxes are held. The interrupt takes about
            # a line itself, so one asked for the very next line is already due as it returns, and the pass is never
            # given a cycle to let go of the mailboxes: the game stopped for good (found with a pass of 24 asks and a
            # row that fell in their publishing, 126 puts-off in a frame). Four lines leave the pass three. The hand
            # count of the handler is about 190 CPU cycles against about 227 in a line; neither is measured.
            DEFER_LINES = 4

            BLANK_LINE = 225
            LINES = 262
            NO_LINE = 0x1FF # VTIME past the last line: the interrupt never comes

            # The effect bit of a held word, and where the effect's number is in the rest.
            EFFECT = 0x8000

            module_function

            def held_most(places) = [MOST, places].max

            def reserve(memory, places: MOST)
              [HELD_COUNT, ROWS_FRAME, PASS_FRAME, NOW, NEW, SONG, PLAIN_SONG, PLAIN_SONG_FRAME, ROW_SONG_ASKED, DEFERRED].each { |name| memory.reserve(name, 2) }
              memory.reserve(HELD, held_most(places) * 4)
            end

            # rt_spc_play_at_row (R0 the song, R1 the row), rt_spc_effect_at_row (R0 the place in the list, R1
            # its first effect, R2 its length, R3 the row), and with +from_lists+ rt_spc_play_from_list_at_row
            # (the same arguments), then the routines they and the interrupt share.
            def emit(asm, memory, places: MOST, from_lists: false, effects: false)
              asm.label("rt_spc_play_at_row")
              asm.inc(asm.abs(memory[ROW_SONG_ASKED]))
              asm.lda(asm.direct(Sound::R1))
              asm.tay
              asm.lda(asm.direct(Sound::R0))
              asm.jsr(asm.abs("rt_row_request"))
              asm.rtl
              emit_play_from_list(asm, memory) if from_lists
              emit_effect(asm) if effects
              emit_request(asm, memory, held_most(places))
              emit_settle(asm, memory)
              emit_send(asm, memory, effects)
              emit_list_edits(asm, memory)
              emit_lines(asm, memory)
              emit_interrupt(asm, memory)
            end

            def emit_play_from_list(asm, memory)
              asm.label("rt_spc_play_from_list_at_row")
              asm.lda(asm.direct(Sound::R0 + 2))
              asm.bne("rt_spc_play_from_list_at_row_out")
              asm.lda(asm.direct(Sound::R0))
              asm.cmp(asm.direct(Sound::R2))
              asm.bcs("rt_spc_play_from_list_at_row_out")
              asm.clc
              asm.adc(asm.direct(Sound::R1))
              asm.inc(asm.abs(memory[ROW_SONG_ASKED]))
              asm.ldy(asm.direct(Memory.register(3)))
              asm.jsr(asm.abs("rt_row_request"))
              asm.label("rt_spc_play_from_list_at_row_out")
              asm.rtl
            end

            def emit_effect(asm)
              asm.label("rt_spc_effect_at_row")
              asm.lda(asm.direct(Sound::R0 + 2))
              asm.bne("rt_spc_effect_at_row_out")
              asm.lda(asm.direct(Sound::R0))
              asm.cmp(asm.direct(Sound::R2))
              asm.bcs("rt_spc_effect_at_row_out")
              asm.clc
              asm.adc(asm.direct(Sound::R1))
              asm.asl
              asm.ora(EFFECT)
              asm.ldy(asm.direct(Memory.register(3)))
              asm.jsr(asm.abs("rt_row_request"))
              asm.label("rt_spc_effect_at_row_out")
              asm.rtl
            end

            # rt_row_request (A the word, Y the row): the request held, or sent at once where its row has
            # gone, with the interrupt masked and the mailboxes held for the time it takes.
            def emit_request(asm, memory, most)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_row_request")
              asm.sei
              asm.pha
              asm.label("rt_row_request_free_busy") # where a checked run logs the hold
              asm.inc(at.call(SoundProgram::BUSY))
              asm.jsr(asm.abs("rt_row_frame_checked"))
              asm.lda(asm.abs(memory[Frame::FRAMES]))
              asm.cmp(at.call(PASS_FRAME))
              asm.beq("rt_row_request_row_kept")
              asm.ldy(0) # the pass began in an earlier frame: its row has gone
              asm.label("rt_row_request_row_kept")
              asm.sty(at.call(NEW))
              asm.ldx(at.call(HELD_COUNT))
              asm.cpx(most * 4)
              asm.bcc("rt_row_request_room")
              emit_full_fault(asm, memory, most)
              asm.label("rt_row_request_room")
              # Place the request after every held one whose row is no later than its own.
              asm.cpx(0)
              asm.label("rt_row_request_place")
              asm.beq("rt_row_request_here")
              asm.dex
              asm.dex
              asm.dex
              asm.dex
              asm.lda(memory.indexed(asm, HELD))
              asm.cmp(at.call(NEW))
              asm.beq("rt_row_request_after")
              asm.bcc("rt_row_request_after")
              asm.sta(memory.indexed(asm, HELD, 4))
              asm.lda(memory.indexed(asm, HELD, 2))
              asm.sta(memory.indexed(asm, HELD, 6))
              asm.cpx(0)
              asm.bra("rt_row_request_place")
              asm.label("rt_row_request_after")
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              asm.label("rt_row_request_here")
              asm.lda(at.call(NEW))
              asm.sta(memory.indexed(asm, HELD))
              asm.pla
              asm.sta(memory.indexed(asm, HELD, 2))
              asm.lda(at.call(HELD_COUNT))
              asm.clc
              asm.adc(4)
              asm.sta(at.call(HELD_COUNT))
              asm.jsr(asm.abs("rt_row_settle"))
              SoundProgram.emit_free(asm, memory, "rt_row_request_free")
              asm.cli
              asm.rts
            end

            # The held list is full: the game stops, naming how many it holds (Faults.too_many_row_requests).
            def emit_full_fault(asm, memory, most)
              fault = memory[Frame::FAULT]
              asm.lda(most)
              asm.sta(asm.abs(fault, Frame::FAULT_FIRST))
              asm.stz(asm.abs(fault, Frame::FAULT_FIRST + 2))
              asm.stz(asm.abs(fault, Frame::FAULT_LIST))
              asm.stz(asm.abs(fault, Frame::FAULT_LIST + 2))
              asm.stz(asm.abs(fault, Frame::FAULT_SECOND))
              asm.stz(asm.abs(fault, Frame::FAULT_SECOND + 2))
              asm.lda(CartridgeFaults::SOUND_ROWS_FULL)
              asm.jml(asm.long("rt_fault"))
            end

            # rt_row_settle (A, X and Y 16 bits wide; the interrupt masked, BUSY held): every held request
            # whose row has come, sent, then the interrupt asked for at the next row, or put off.
            def emit_settle(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_row_settle")
              asm.lda(at.call(HELD_COUNT))
              asm.beq("rt_row_settle_idle")
              asm.jsr(asm.abs("rt_row_now"))
              asm.sta(at.call(NOW))
              asm.lda(at.call(HELD))
              asm.cmp(at.call(NOW))
              asm.beq("rt_row_settle_due")
              asm.bcs("rt_row_settle_future")
              asm.label("rt_row_settle_due")
              asm.lda(at.call(HELD, 2))
              asm.jsr(asm.abs("rt_row_send"))
              asm.bcs("rt_row_settle_unsent")
              asm.jsr(asm.abs("rt_row_dropped"))
              asm.bra("rt_row_settle")
              asm.label("rt_row_settle_future")
              asm.lda(at.call(HELD))
              asm.jsr(asm.abs("rt_row_asked_for"))
              asm.jsr(asm.abs("rt_row_now"))
              asm.sta(at.call(NOW))
              asm.lda(at.call(HELD)) # its line began before the interrupt was asked for: send it now
              asm.cmp(at.call(NOW))
              asm.beq("rt_row_settle")
              asm.bcc("rt_row_settle")
              asm.rts
              asm.label("rt_row_settle_idle")
              asm.lda(NO_LINE)
              asm.sta(asm.abs(Console::SNESHardware::VTIMEL))
              asm.rts
              asm.label("rt_row_settle_unsent") # the sound unit did not answer: again a few lines later
              asm.label("rt_row_later")
              asm.jsr(asm.abs("rt_row_now"))
              asm.sta(at.call(NOW))
              asm.clc
              asm.adc(DEFER_LINES)
              asm.jsr(asm.abs("rt_row_asked_for"))
              asm.jsr(asm.abs("rt_row_now"))
              asm.cmp(at.call(NOW)) # the line moved on before it was asked for: ask once more
              asm.bne("rt_row_later")
              asm.rts
            end

            # rt_row_send (A the held word; carry set where nothing was sent): once the sound unit has answered the
            # command before, the request in one turn of the mailboxes. An effect goes as the blank's interrupt
            # sends its asks (SoundProgram#emit_asks_sent), its bit alone. A song goes as ROW_SONG with its number
            # in mailbox 2, and is kept as what the game wants (WANTED) and in the word the next mark sends
            # (PUBLISHED), so that mark does not take it back.
            def emit_send(asm, memory, effects)
              h = Console::SNESHardware
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_row_send")
              asm.tax
              asm.sep(0x20)
              asm.ldy(SoundProgram.patience(memory))
              asm.label("rt_row_send_wait")
              SoundProgram.emit_turn_answered(asm, memory)
              asm.beq("rt_row_send_turn")
              asm.dey
              asm.bne("rt_row_send_wait")
              asm.rep(0x20)
              asm.sec
              asm.rts
              asm.label("rt_row_send_turn")
              asm.rep(0x20)
              if effects
                asm.txa
                asm.and_a(EFFECT)
                asm.beq("rt_row_send_song")
                asm.txa
                asm.and_a(~EFFECT & 0xFFFF)
                asm.tax
                asm.lda(asm.long_x("rt_spc_effect_asked_bits"))
                asm.sta(asm.abs(h::APUIO2)) # the first eight effects' bits in mailbox 2, the next eight's in mailbox 3
                asm.lda(asm.long_x("rt_spc_effect_places"))
                asm.lsr
                asm.sep(0x20)
                asm.ora(SoundProgram::EFFECT_BITS)
                asm.bra("rt_row_send_command")
                asm.label("rt_row_send_song")
                asm.widths(a16: true, xy16: true)
              end
              asm.lda(at.call(PLAIN_SONG)) # a plain request of this pass is stamped after the row's: it stays what the mark sends
              asm.bne("rt_row_send_song_kept")
              if SoundProgram.counts_blanks?(memory)
                asm.lda(asm.abs(memory[Frame::FRAMES]))
                asm.inc
                asm.cmp(at.call(PLAIN_SONG_FRAME))
                asm.beq("rt_row_send_song_kept")
              end
              asm.txa
              asm.sta(at.call(SoundProgram::WANTED))
              asm.lda(at.call(SoundProgram::PUBLISHED))
              asm.and_a(0xFF00)
              asm.sta(at.call(SONG))
              asm.txa
              asm.and_a(0x00FF)
              asm.ora(at.call(SONG))
              asm.sta(at.call(SoundProgram::PUBLISHED))
              asm.label("rt_row_send_song_kept")
              asm.sep(0x20)
              asm.txa
              asm.sta(asm.abs(h::APUIO2))
              asm.lda(SoundProgram::ROW_SONG)
              asm.label("rt_row_send_command")
              asm.sta(asm.abs(h::APUIO1))
              SoundProgram.emit_turn_sent(asm, memory, "rt_turn_stepped_6")
              asm.rep(0x20)
              asm.clc
              asm.rts
            end

            # rt_row_dropped: the earliest held request taken out, the rest moved up. rt_row_overdue: every
            # held request's row made 0. rt_row_frame_checked: held requests of a frame that has ended made
            # overdue, since their rows are of a frame that is over.
            def emit_list_edits(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_row_dropped")
              asm.lda(at.call(HELD_COUNT))
              asm.sec
              asm.sbc(4)
              asm.sta(at.call(HELD_COUNT))
              asm.ldx(0)
              asm.label("rt_row_dropped_next")
              asm.cpx(at.call(HELD_COUNT))
              asm.beq("rt_row_dropped_done")
              asm.lda(memory.indexed(asm, HELD, 4))
              asm.sta(memory.indexed(asm, HELD))
              asm.inx
              asm.inx
              asm.bra("rt_row_dropped_next")
              asm.label("rt_row_dropped_done")
              asm.rts

              asm.label("rt_row_frame_checked")
              asm.lda(asm.abs(memory[Frame::FRAMES]))
              asm.cmp(at.call(ROWS_FRAME))
              asm.beq("rt_row_frame_checked_done")
              asm.sta(at.call(ROWS_FRAME))
              asm.ldx(0)
              asm.lda(0)
              asm.label("rt_row_frame_checked_next")
              asm.cpx(at.call(HELD_COUNT))
              asm.beq("rt_row_frame_checked_done")
              asm.sta(memory.indexed(asm, HELD))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              asm.bra("rt_row_frame_checked_next")
              asm.label("rt_row_frame_checked_done")
              asm.rts
            end

            # rt_row_now: A the row the picture is on (OPVCT, through Blank#emit_line_now), line 225 being 0.
            # rt_row_asked_for: the interrupt asked for at the row in A, written to VTIME as a line.
            def emit_lines(asm, _memory)
              asm.label("rt_row_now")
              Blank.emit_line_now(asm)
              asm.cmp(BLANK_LINE)
              asm.bcc("rt_row_now_after_wrap")
              asm.sec
              asm.sbc(BLANK_LINE)
              asm.rts
              asm.label("rt_row_now_after_wrap")
              asm.clc
              asm.adc(LINES - BLANK_LINE)
              asm.rts

              asm.label("rt_row_asked_for")
              asm.clc
              asm.adc(BLANK_LINE)
              asm.cmp(LINES)
              asm.bcc("rt_row_asked_for_line")
              asm.sec
              asm.sbc(LINES)
              asm.label("rt_row_asked_for_line")
              asm.sta(asm.abs(Console::SNESHardware::VTIMEL))
              asm.rts
            end

            # rt_row_interrupt, the timed interrupt: acknowledged by a read of TIMEUP, then every held request
            # whose row has come sent (#emit_settle) unless the pass is in the middle of a command of its own
            # (BUSY), which puts the rest off a few lines (DEFER_LINES).
            def emit_interrupt(asm, memory)
              h = Console::SNESHardware
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_row_interrupt")
              asm.rep(0x30)
              asm.pha
              asm.phx
              asm.phy
              asm.phb
              asm.sep(0x20)
              asm.lda(0x80)
              asm.pha
              asm.plb
              asm.lda(asm.abs(h::TIMEUP))
              asm.rep(0x20)
              asm.lda(at.call(SoundProgram::BUSY))
              asm.beq("rt_row_interrupt_free")
              asm.inc(at.call(DEFERRED))
              asm.jsr(asm.abs("rt_row_later"))
              asm.jump("rt_row_interrupt_out")
              asm.label("rt_row_interrupt_free")
              asm.label("rt_row_interrupt_sent_busy") # where a checked run logs the hold
              asm.inc(at.call(SoundProgram::BUSY))
              asm.jsr(asm.abs("rt_row_frame_checked"))
              asm.jsr(asm.abs("rt_row_settle"))
              SoundProgram.emit_free(asm, memory, "rt_row_interrupt_sent")
              asm.label("rt_row_interrupt_out")
              asm.plb
              asm.ply
              asm.plx
              asm.pla
              asm.rti
            end
          end
        end
      end
    end
  end
end
