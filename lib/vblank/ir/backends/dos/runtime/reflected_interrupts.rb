# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # THE TIMER'S AND THE SOUND BLASTER'S INTERRUPTS SERVED WHILE DOS WORKS, in a build that
          # wants its sound to play on through a call to DOS (DOS#reflects_interrupts?). Without
          # this a call (Flat, "Calling DOS from protected mode") only counts the timer's ticks and
          # keeps the card's line shut, so a song stops for as long as DOS takes and the card plays
          # its last half over and over.
          #
          # The games of the time kept their sound going through a disk's read: their interrupts
          # stayed on while DOS worked, and where such a game ran in protected mode its DPMI host
          # handed an interrupt that came in real mode up to the game's own handler (the DPMI
          # specification calls this reflection). This is the same with no host. At the vector the
          # controller raises in real mode is a routine of 16-bit code that keeps the registers,
          # goes into protected mode on a stack of its own, does what the program's own handler
          # does, comes back down and returns into DOS. SS:SP there is DOS's or the BIOS's, often a
          # small stack, so only the registers go on it.
          #
          # ### What waits
          #
          # The keyboard's byte is still kept and given to the game after the call
          # (rt_real_keyboard). So while a half of the card's buffer is mixed, which lets interrupts
          # in, every line but the timer's is masked: a key taken there would jump that queue, and
          # the floppy's or a disk's interrupt would reach a table with no routine for it. They are
          # served when the processor is down again.
          #
          # ### A20
          #
          # A call can be in real mode with A20 off (Flat, "Code above 1 MB"). Where the handlers'
          # code or what they read is above 1 MB, the line is looked at before going up, and a tick
          # that finds it off is counted and made up after the call.
          #
          # Going to protected mode and back leaves every segment register with a limit of 64K, so a
          # real-mode driver that holds bigger ones while interrupts are on would lose them.
          #
          # +samples+ is whether the card plays recordings, and +above_1mb+ whether anything the
          # handlers run or read is above the first megabyte.
          ReflectedInterrupts = Data.define(:samples, :above_1mb) do
            # The real-mode SP and SS of the interrupted code, and the controller's mask while a
            # half is mixed.
            def reserve(memory)
              memory.reserve(self.class::SAVED, 8)
              memory.reserve(self.class::STACK, self.class::STACK_BYTES)
            end

            # The real interrupt table's entries for the lines served, with ES nought.
            def emit_vectors(asm)
              lines = { timer: "rt_reflect_timer" }
              lines[:sound_blaster] = "rt_reflect_sound" if samples
              lines.each do |line, routine|
                at = (Flat::INTERRUPT_BASE + Flat::IRQS.fetch(line)) * 4
                asm.mov_offset(:ax, routine)
                asm.mov(X86.mem(nil, at, seg: :es, size: 16), :ax)
                asm.mov(X86.mem(nil, at + 2, seg: :es, size: 16), :cs)
              end
            end

            # The first controller's mask in real mode, for a game whose card plays: DOS's own
            # (+dos_mask+), with the card's line as the game had it (+game_mask+). Each is a place
            # in memory. Changes AX and BL.
            def emit_master_mask(asm, dos_mask, game_mask)
              card = 1 << Console::DOSHardware::SOUND_BLASTER_IRQ
              asm.mov(:al, dos_mask)
              asm.and(:al, 0xFF ^ card)
              asm.mov(:bl, game_mask)
              asm.and(:bl, card)
              asm.or(:al, :bl)
              asm.out_byte(0x21)
            end

            # The 16-bit halves, in the first 64K of the code: from real mode up, and back down. The
            # timer's ends as the caller says: +bios_tick+ emits what keeps the BIOS's time and
            # answers the controller, +tick_missed+ what counts a tick that could not be served.
            def emit_real_routines(asm, memory, bios_tick:, tick_missed:)
              emit_way_up(asm, memory, "rt_reflect_timer")
              emit_way_down(asm, memory, "rt_reflect_timer")
              asm.label("rt_reflect_timer_resume")
              bios_tick.call
              emit_return(asm)
              if above_1mb
                asm.label("rt_reflect_timer_no_a20")
                emit_data_segment(asm)
                tick_missed.call
                asm.jmp("rt_reflect_timer_resume")
              end
              emit_real_sound_routine(asm, memory) if samples
            end

            # The 32-bit halves: the segments and the stack as a handler of the program's finds
            # them, and the handler's work.
            def emit_handlers(asm, memory)
              emit_timer_handler(asm, memory)
              emit_sound_handler(asm, memory) if samples
            end

            private

            # The timer's work without its answer to the controller, which the real-mode half gives.
            def emit_timer_handler(asm, memory)
              asm.label("rt_reflect_timer_up")
              emit_protected_segments(asm, memory)
              asm.inc(X86.mem(nil, memory[Frame::TIMER_TICKS], size: 32))
              asm.call("rt_chiplog_timer") if memory.reserved?(ChipLogs::VOICE_TABLE)
              asm.call("rt_music_timer_wake") if memory.reserved?(Music::NEXT_WAKE)
              asm.jmp_far_to_code16(Flat::SELECTORS.fetch(:code16), "rt_reflect_timer_down")
            end

            # rt_sample_irq called as the interrupt calls it (the flags, CS and the place to come
            # back to), with every line but the timer's masked while it lets interrupts in.
            def emit_sound_handler(asm, memory)
              mask = X86.mem(nil, memory[self.class::SAVED] + 4, size: 8)
              asm.label("rt_reflect_sound_up")
              emit_protected_segments(asm, memory)
              asm.in_byte(0x21)
              asm.mov(mask, :al)
              asm.mov(:al, 0xFF ^ (1 << Flat::IRQS.fetch(:timer)))
              asm.out_byte(0x21)
              asm.pushf
              asm.push(:cs)
              asm.call("rt_sample_irq")
              asm.cli
              asm.mov(:al, mask)
              asm.out_byte(0x21)
              asm.jmp_far_to_code16(Flat::SELECTORS.fetch(:code16), "rt_reflect_sound_down")
            end

            def emit_protected_segments(asm, memory)
              asm.mov_segment(:ax, :data)
              %i[ds es ss].each { |register| asm.mov(register, :ax) }
              asm.mov(:esp, memory[self.class::STACK] + self.class::STACK_BYTES)
              asm.mov_segment(:ax, :flat0)
              asm.mov(:fs, :ax)
              asm.mov_segment(:ax, :art)
              asm.mov(:gs, :ax)
              emit_flags_cleared(asm)
            end

            # The flags here are the interrupted real-mode code's, and real mode lets its code leave
            # NT set. With NT set the next IRET in protected mode is a return to another task, and
            # there is none (Intel's manual, IRET), so the machine stops. Every flag is cleared but
            # the one that always reads one, which clears DF too.
            def emit_flags_cleared(asm)
              asm.mov(:eax, 2)
              asm.push(:eax)
              asm.popf
            end

            def emit_real_sound_routine(asm, memory)
              emit_way_up(asm, memory, "rt_reflect_sound")
              emit_way_down(asm, memory, "rt_reflect_sound")
              asm.label("rt_reflect_sound_resume")
              emit_return(asm)
              return unless above_1mb

              # The card raises nothing more until it is told it was heard. Its half plays again.
              asm.label("rt_reflect_sound_no_a20")
              asm.mov(:dx, Console::DOSHardware::SOUND_BLASTER_STATUS)
              asm.in_from_dx(:al)
              asm.mov(:al, Console::DOSHardware::END_OF_INTERRUPT)
              asm.out_byte(Console::DOSHardware::INTERRUPT_CONTROLLER)
              asm.jmp("rt_reflect_sound_resume")
            end

            # +name+, the routine the real interrupt table names: every register kept, A20 looked at
            # where it matters, the interrupted stack kept, and into protected mode at +name+_up.
            def emit_way_up(asm, memory, name)
              saved = memory[self.class::SAVED]
              asm.label(name)
              asm.pushad
              %i[ds es fs gs].each { |register| asm.push(register) }
              emit_data_segment(asm)
              if above_1mb
                Flat.emit_a20_check(asm, off: "#{name}_no_a20")
                emit_data_segment(asm)
              end
              asm.mov(X86.mem(nil, saved, size: 16), :sp)
              asm.mov(X86.mem(nil, saved + 2, size: 16), :ss)
              asm.mov_offset(:si, "rt_gdtr")
              asm.lgdt(X86.mem(:si, 0, seg: :cs))
              asm.mov_offset(:si, "rt_idtr")
              asm.lidt(X86.mem(:si, 0, seg: :cs))
              asm.mov_from_cr0(:eax)
              asm.or(:eax, Flat::PROTECTION_ENABLE)
              asm.mov_to_cr0(:eax)
              asm.jmp_far_to_code32(Flat::SELECTORS.fetch(:code), "#{name}_up")
            end

            # +name+_down, 16-bit protected code: back to real mode, its interrupt table and the
            # interrupted stack, and on into what follows (+name+_resume).
            def emit_way_down(asm, memory, name)
              saved = memory[self.class::SAVED]
              asm.label("#{name}_down")
              asm.mov(:ax, Flat::SELECTORS.fetch(:real_data))
              %i[ds es fs gs ss].each { |register| asm.mov(register, :ax) }
              asm.mov_from_cr0(:eax)
              asm.and(:eax, 0xFFFF_FFFE)
              asm.mov_to_cr0(:eax)
              asm.jmp_far_to_real("#{name}_real")
              asm.label("#{name}_real")
              emit_data_segment(asm)
              asm.mov(:ss, X86.mem(nil, saved + 2, size: 16))
              asm.mov(:sp, X86.mem(nil, saved, size: 16))
              asm.mov_offset(:si, "rt_real_idtr")
              asm.lidt(X86.mem(:si, 0, seg: :cs))
            end

            def emit_data_segment(asm)
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
            end

            def emit_return(asm)
              %i[gs fs es ds].each { |register| asm.pop(register) }
              asm.popad
              asm.iret
            end
          end

          ReflectedInterrupts::SAVED = "rt reflect saved"
          ReflectedInterrupts::STACK = "rt reflect stack"
          ReflectedInterrupts::STACK_BYTES = 1024
        end
      end
    end
  end
end
