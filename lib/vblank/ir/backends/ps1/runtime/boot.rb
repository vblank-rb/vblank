# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # From the program's first instruction to the game's first line.
          #
          # Whatever loaded the program (the BIOS from a disc, an emulator, a loader over a serial cable)
          # jumps to its entry point with the stack pointer set and nothing else promised. So the
          # runtime takes the console over: interrupts off, its own stack, gp at the game's numbers, its
          # own interrupt handler, the graphics chip set up and its memory cleared, the sound chip quiet.
          # It makes no call into the BIOS, then or later, so the program behaves the same whichever BIOS
          # is in the console, or none.
          #
          # The interrupt handler. On an interrupt the R3000 jumps to 80000080h, in the part of RAM the
          # BIOS's kernel keeps for itself. The runtime writes four instructions there that jump to its own
          # handler (Frame#emit_interrupt): a LUI and an ORI to put the handler's address in k0, a JR k0,
          # and a NOP for its delay slot. k0 is the one register the handler may change before it has
          # saved the others. Then the processor's instruction cache is emptied, so that it is those four
          # words an interrupt runs and not the BIOS's, which it may still hold
          # (#emit_instruction_cache_emptied).
          #
          # The buttons held from power-on are read before anything that takes a frame: a player's hand is
          # on the pad before the console is on. They are the first pass's (Frame::HELD), kept in s0 until
          # the game's region of RAM is cleared, and the third and fourth players' on the stack.
          module Boot
            module_function

            # rt_boot: the console made ready, then the game's main routine, +main+, for good.
            #
            # +counted+ for a game that reads how many frames it has shown since power-on. Setting up can take
            # frames (reading the pad, copying pictures into video RAM and sounds into sound memory), and those
            # are shown frames like any other, so such a game counts them from as soon as its handler is in
            # place (#emit_counting_on), and hands the count to the interrupt as setting up ends
            # (#emit_counting_handed_over).
            def emit(asm, memory, main:, counted: false)
              h = Console::PS1Hardware
              asm.label("rt_boot")
              asm.mtc0(:zero, R3000::COP0_STATUS) # every interrupt off
              asm.li(:sp, Memory::STACK_TOP)
              asm.li(:gp, Memory::BASE)
              asm.lui(:fp, Memory::SCRATCHPAD_FIRST >> 16)
              emit_instruction_cache_on(asm, h)
              asm.lui(:s1, h::IO >> 16) # s1: the ports, for the rest of the boot
              emit_interrupts_quiet(asm, h)
              # For Frame::END_LINES, and, raising its interrupt at its target, for DriverTimer.
              timer1 = h::TIMER1_COUNTS_LINES | (DriverTimer.any?(memory) ? h::TIMER1_EVERY_TARGET : 0)
              emit_port_word(asm, h::TIMER1_MODE, timer1)
              emit_handler_installed(asm, h)
              emit_instruction_cache_emptied(asm, h)
              emit_counting_on(asm, h) if counted
              asm.jal("rt_pads_start")
              asm.jal("rt_pads_now")
              asm.move(:s0, :v0)
              pads = Pads.pads(memory)
              # The third and fourth players' buttons wait on the stack, which the clearing leaves alone.
              if pads == 4
                asm.addiu(:sp, :sp, -4)
                asm.sw(:v1, 0, :sp)
              end
              emit_sound_quiet(asm, h)
              emit_graphics_chip(asm, h)
              emit_region_cleared(asm, memory)
              asm.sw(:s0, Runtime.at(memory, Frame::HELD), :gp)
              emit_other_players_from_power_on(asm, memory, pads) if pads > 1
              asm.li(:t0, 1)
              asm.sw(:t0, Runtime.at(memory, Pads::READ_AT_POWER_ON), :gp)
              # Must start after the region and the scratchpad are cleared, which would wipe its state. The
              # chip's drawing settings are its first commands.
              asm.jal("rt_draw_list_start")
              emit_drawing_settings(asm, h)
              asm.jal("rt_start")
              emit_counting_handed_over(asm, memory) if counted
              emit_interrupts_on(asm, h, counted: counted, timer: DriverTimer.any?(memory))
              # The game starts as a frame starts, so its first pass ends in a frame after the one the
              # program was loaded in, where a reader of the run finds it waiting. It waits for two
              # blanks: the pads' reading the second begins is the second pass's buttons (Pads), and the
              # first comes too soon after power-on for the pads to have moved on from the buttons held
              # then, which the first pass has already.
              asm.jal("rt_sleep_until_vblank")
              asm.jal("rt_sleep_until_vblank")
              asm.jal(main)
              asm.label("rt_main_returned")
              asm.j("rt_halt")
              emit_gp0_port_word(asm, h)
            end

            # The players past the first, from power-on, in a game that reads them (Pads.pads): the third and
            # fourth's buttons off the stack, and the players connected counted from the buttons held, as the
            # interpreter counts a button held from the start.
            def emit_other_players_from_power_on(asm, memory, pads)
              if pads == 4
                asm.lw(:v1, 0, :sp)
                asm.addiu(:sp, :sp, 4)
                asm.sw(:v1, Runtime.at(memory, Pads::TAP_HELD), :gp)
              else
                asm.move(:v1, :zero)
              end
              asm.jal("rt_pads_connected") { asm.move(:v0, :s0) }
              asm.lw(:t0, Runtime.at(memory, Pads::PAD_CONNECTED), :gp)
              asm.sw(:t0, Runtime.at(memory, Pads::CONNECTED), :gp)
            end

            # rt_gp0_port_word: the word in a0 stored to the graphics chip's drawing port by the processor,
            # once the chip signals it has room (GPUSTAT bit 28). Two things take this way, each once the list
            # of drawing commands has been sent and taken (DrawList), so they come after it: the copies of the
            # pictures into video RAM at power-on (Paint's rt_paint_upload), and the faces of a place
            # (Faces#emit_port_command says why). Everything else drawn goes in that list.
            #
            # A command of several words is sent whole: its first word through rt_gp0_port_word, and the
            # rest stored to GP0 straight after, through t1, which it leaves holding the ports' base. The
            # chip signals it has no room for a command's last word until it holds the whole command
            # (Beetle PSX measured: a copy into video RAM, asked for between its words, waited for ever).
            def emit_gp0_port_word(asm, h)
              asm.label("rt_gp0_port_word")
              asm.lui(:t1, h::IO >> 16)
              asm.lui(:t3, h::GPUSTAT_READY_FOR_COMMAND >> 16)
              asm.label("rt_gp0_port_word_wait")
              asm.lw(:t2, h::GP1 & 0xFFFF, :t1)
              asm.and(:t2, :t2, :t3)
              asm.beq(:t2, :zero, "rt_gp0_port_word_wait")
              asm.sw(:a0, h::GP0 & 0xFFFF, :t1)
              asm.jr(:ra)
            end

            # The instruction cache on. The processor keeps the last 4K of code it ran in a cache inside
            # itself, and runs code from there without going out to RAM for each instruction, but only
            # once the cache control register (FFFE0130h) allows it. Sony's BIOS sets it to 0001E988h
            # before it starts a program (psx-spx, "Cache Control"), so a program loaded from a disc or by
            # a loader finds it on; a program started at power-on, as ruby-ps1-emulator starts one,
            # finds it off, and runs its loops several times slower. So the runtime sets the BIOS's value
            # itself, which changes nothing on a console the BIOS has already set it on.
            def emit_instruction_cache_on(asm, h)
              asm.li(:t0, h::CACHE_CONTROL_SET_BY_BIOS)
              asm.li(:t1, h::CACHE_CONTROL)
              asm.sw(:t0, 0, :t1)
            end

            # Nothing the BIOS left pending reaches the processor: every interrupt masked off, and every one
            # that has happened cleared.
            def emit_interrupts_quiet(asm, h)
              asm.sw(:zero, h::I_MASK & 0xFFFF, :s1)
              asm.sw(:zero, h::I_STAT & 0xFFFF, :s1)
            end

            # The four words at the exception vector: LUI k0, hi; ORI k0, k0, lo; JR k0; NOP. Each made from
            # the handler's address at run time, from the instructions' own encodings with the halves of
            # the address filled in.
            def emit_handler_installed(asm, h)
              asm.la(:t0, "rt_interrupt")
              asm.li(:t3, h::EXCEPTION_VECTOR)
              asm.srl(:t1, :t0, 16)
              asm.lui(:t2, 0x3C1A) # LUI k0, 0
              asm.or(:t1, :t1, :t2)
              asm.sw(:t1, 0, :t3)
              asm.andi(:t1, :t0, 0xFFFF)
              asm.lui(:t2, 0x375A) # ORI k0, k0, 0
              asm.or(:t1, :t1, :t2)
              asm.sw(:t1, 4, :t3)
              asm.li(:t1, 0x0340_0008) # JR k0
              asm.sw(:t1, 8, :t3)
              asm.sw(:zero, 12, :t3)
            end

            # The instruction cache emptied, so the handler just written is the one an interrupt runs.
            #
            # The cache holds copies of the instructions the processor ran last, and a word stored to RAM
            # does not reach the copy. A console that took an interrupt under its BIOS has the BIOS's
            # four words at the exception vector in its cache, and would go on running those: the BIOS's
            # handler, with the runtime's sitting unread in RAM beneath it.
            #
            # The processor has no instruction that empties its cache. What it has is a bit in its status
            # register, "isolate cache" (bit 16): while it is set, loads and stores go to the cache itself
            # and never reach RAM or the ports. With the cache control register in its tag test mode
            # (804h), a nought stored to the first word of a line of four marks all four as holding
            # nothing; then, in its ordinary mode (800h), a nought is stored over every word. That is the
            # BIOS's own FlushCache, step for step (psx-spx, "CPU Specifications", cache isolation).
            #
            # Three things it must mind. It runs from the uncached mirror of RAM (the same bytes at
            # A0000000h as at 80000000h, never fetched through the cache), since a processor with its
            # cache isolated runs whatever the cache holds and asks RAM for nothing; so it is written with
            # no jump that names an address, only branches, which count from where they are. It touches
            # no memory while the bit is set, the stack included. And the cache control register is itself
            # reached by a store, so the bit is cleared before each write to it. Interrupts are off
            # throughout: the status register holds the one bit and nothing else.
            #
            # The cache is 4K, 1024 words in 256 lines, and it is left on, as the BIOS leaves it.
            def emit_instruction_cache_emptied(asm, h)
              control = lambda do |value|
                asm.li(:t0, value)
                asm.sw(:t0, 0, :t1)
              end
              every = lambda do |label, step|
                asm.lui(:t2, h::SR_ISOLATE_CACHE >> 16)
                asm.mtc0(:t2, R3000::COP0_STATUS)
                asm.nop # an instruction for the change to take hold before the first store
                asm.move(:t3, :zero)
                asm.label(label)
                asm.sw(:zero, 0, :t3)
                asm.addiu(:t3, :t3, step)
                asm.bne(:t3, :t4, label)
                asm.mtc0(:zero, R3000::COP0_STATUS)
                asm.nop
              end
              asm.la(:t0, "rt_cache_uncached")
              asm.lui(:t1, h::UNCACHED >> 16)
              asm.or(:t0, :t0, :t1)
              asm.jr(:t0)
              asm.label("rt_cache_uncached")
              asm.li(:t1, h::CACHE_CONTROL)
              asm.li(:t4, h::INSTRUCTION_CACHE_BYTES)
              control.call(h::CACHE_CONTROL_TAG_TEST)
              every.call("rt_cache_lines", h::INSTRUCTION_CACHE_LINE_BYTES)
              control.call(h::CACHE_CONTROL_CACHE_ON)
              every.call("rt_cache_words", 4)
              control.call(h::CACHE_CONTROL_SET_BY_BIOS)
              asm.la(:t0, "rt_cache_emptied")
              asm.jr(:t0)
              asm.label("rt_cache_emptied")
            end

            # The sound chip's main volume at nought, and the chip off, until a game's sound is made.
            def emit_sound_quiet(asm, h)
              asm.sh(:zero, h::SPU_MAIN_VOLUME & 0xFFFF, :s1)
              asm.sh(:zero, (h::SPU_MAIN_VOLUME + 2) & 0xFFFF, :s1)
              asm.sh(:zero, h::SPU_CONTROL & 0xFFFF, :s1)
            end

            # The graphics chip reset and told to show 320 × 240 from the top left of video RAM, with the
            # picture off. The picture comes on at the end of the first pass (Frame).
            def emit_graphics_chip(asm, h)
              gp1 = ->(value) { emit_port_word(asm, h::GP1, value) }
              gp1.call(h::GP1_RESET)
              gp1.call(h::GP1_DISPLAY_ON | 1) # off
              gp1.call(h::GP1_DISPLAY_MODE | h::DISPLAY_MODE_320_BY_240)
              gp1.call(h::GP1_HORIZONTAL_RANGE | h::HORIZONTAL_FIRST | (h::HORIZONTAL_LAST << 12))
              gp1.call(h::GP1_VERTICAL_RANGE | h::VERTICAL_FIRST | (h::VERTICAL_LAST << 10))
              gp1.call(h::GP1_DISPLAY_START)
            end

            # The chip's drawing settings, the first commands in the list (Runtime::DrawList): drawing
            # allowed anywhere, and every pixel of video RAM black, four fills of 512 × 256 (a fill is at
            # most 1023 across and 511 down).
            def emit_drawing_settings(asm, h)
              setting = lambda do |value|
                asm.li(:a0, value)
                DrawList.emit_command(asm, 1)
              end
              setting.call(h::GP0_DRAWING_AREA_TOP_LEFT)
              # The chip may draw anywhere in video RAM: the processor keeps every drawing inside the screen,
              # and a tear-free screen's second page is below the first (Runtime::Paint).
              setting.call(h::GP0_DRAWING_AREA_BOTTOM_RIGHT | (h::VRAM_WIDTH - 1) | ((h::VRAM_HEIGHT - 1) << 10))
              setting.call(h::GP0_DRAWING_OFFSET)
              # The draw mode, once, before anything is drawn: drawing where the picture shown is allowed.
              # A screen of one page always draws where it is shown, and the chip's reset leaves that bit
              # clear; Beetle PSX draws there either way, and a console's chip may not. A picture's own
              # draw mode (Runtime::Paint#emit_blit) sets the bit again with its texture page.
              setting.call(h::GP0_DRAW_MODE | h::DRAW_ON_SHOWN_PICTURE)
              [[0, 0], [512, 0], [0, 256], [512, 256]].each do |x, y|
                DrawList.emit_command(asm, 3) { asm.lui(:a0, h::GP0_FILL >> 16) }
                asm.li(:t0, (y << 16) | x)
                asm.sw(:t0, DrawList.word_offset_bytes(1), :t1)
                asm.li(:t0, (256 << 16) | 512)
                asm.sw(:t0, DrawList.word_offset_bytes(2), :t1)
              end
            end

            def emit_port_word(asm, port, value)
              asm.li(:t0, value)
              asm.sw(:t0, port & 0xFFFF, :s1)
            end

            # The game's region of RAM and of the scratchpad, as far as the build used each, set to nought a
            # word at a time. The scratchpad holds whatever it held before power-on, as RAM does.
            def emit_region_cleared(asm, memory)
              [[Memory::FIRST, memory.used, "rt_boot_clear"], [Memory::SCRATCHPAD_FIRST, memory.scratchpad_used, "rt_boot_clear_fast"]].each do |first, used, label|
                asm.li(:t0, first)
                asm.li(:t1, first + used)
                asm.label(label)
                asm.beq(:t0, :t1, "#{label}_done")
                asm.sw(:zero, 0, :t0)
                asm.b(label) { asm.addiu(:t0, :t0, 4) }
                asm.label("#{label}_done")
              end
            end

            # The frames setting up takes, counted in k1. The region the interrupt keeps FRAMES in is not
            # cleared yet, and is cleared later, so while setting up the count is kept in k1, a register that
            # is the interrupt's alone (R3000::REGISTERS): nought means the interrupt does all its work, and
            # anything else that it only counts blanks, k1 being one more than the blanks counted
            # (Frame#emit_interrupt_counting). Only the blank's interrupt is let through, and a blank that
            # began since the boot quietened the interrupts is still waiting, so it is counted at once.
            def emit_counting_on(asm, h)
              asm.li(:k1, 1)
              asm.li(:t0, h::IRQ_VBLANK)
              asm.sw(:t0, h::I_MASK & 0xFFFF, :s1)
              asm.li(:t0, h::SR_INTERRUPTS_ON)
              asm.mtc0(:t0, R3000::COP0_STATUS)
            end

            # The blanks counted in k1 become FRAMES, and k1 nought hands the interrupt its whole work, with
            # every interrupt held off meanwhile; #emit_interrupts_on lets them in again, a blank that began
            # meanwhile still waiting.
            def emit_counting_handed_over(asm, memory)
              asm.mtc0(:zero, R3000::COP0_STATUS)
              asm.addiu(:t0, :k1, -1)
              asm.sw(:t0, Runtime.at(memory, Frame::FRAMES), :gp)
              asm.move(:k1, :zero)
            end

            # The vertical blank's interrupt and the pad's (Pads) let through to the processor, and
            # the processor told to take them. +counted+ keeps a blank that began while setting up
            # handed its count over waiting (#emit_counting_handed_over), so the interrupt counts it
            # as soon as it is on, and clears only the pad's, which the pad's reading while setting
            # up left behind with no conversation of the interrupt's under way. +timer+ lets the
            # line timer's through too (DriverTimer).
            def emit_interrupts_on(asm, h, counted: false, timer: false)
              asm.lui(:t1, h::IO >> 16)
              if counted
                asm.li(:t0, ~h::IRQ_PAD & 0xFFFF_FFFF)
                asm.sw(:t0, h::I_STAT & 0xFFFF, :t1)
              else
                asm.sw(:zero, h::I_STAT & 0xFFFF, :t1)
              end
              asm.li(:t0, h::IRQ_VBLANK | h::IRQ_PAD | h::IRQ_TIMER2 | (timer ? h::IRQ_TIMER1 : 0))
              asm.sw(:t0, h::I_MASK & 0xFFFF, :t1)
              asm.li(:t0, h::SR_INTERRUPTS_ON)
              asm.mtc0(:t0, R3000::COP0_STATUS)
            end
          end
        end
      end
    end
  end
end
