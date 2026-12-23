# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # From power-on to the game's first line.
          #
          # The console's own start-up program checks the cartridge's logo and header and then jumps
          # to 0x0100, where the header's first four bytes jump on to here. From here the console is
          # ours, and it is in no known state, so everything is set up before the game runs:
          #
          # - the processor is put in double speed, which only a Color has: twice the instructions
          #   in every frame, and a game's 32-bit arithmetic needs them;
          # - the display is switched off, which is the only time video memory can be written
          #   freely, and stays off — showing white — until the game's first frame is ready, as the
          #   interpreter holds its picture off until then;
          # - work memory, the processor's quick memory and video memory are cleared, so every
          #   variable starts at nought, as the interpreter's do;
          # - the little routine that fills the sprite table is copied into quick memory, since
          #   while that copy runs the processor can read nothing else;
          # - sound is switched on, and the vertical-blank interrupt, which signals a frame has been
          #   drawn, is switched on;
          # - in a game that reads `frames_since_power_on`, the timer counts the frames the screen
          #   is off for, from the moment it goes off (Runtime::Frame#emit_dark_start).
          #
          # Then the game's main routine is called. A game whose routine ends stops there.
          module Boot
            module_function

            # The processor's fixed entry points: the eight one-byte calls (unused, so each goes
            # nowhere harmful), the five interrupts, and the jump from the header. The timer's
            # plays a sample of a recording in a game that plays one (+clips+, Runtime::Clips), and
            # counts the frames the screen is off for in a game that counts them (+dark+,
            # Runtime::Frame#emit_dark_tick).
            def vector_sections(clips: false, dark: false, timer: false)
              vectors = SM83.new("vectors", home: 0)
              8.times { vectors.bytes_of([0xC9] + ([0x00] * 7)) } # each RST: a return
              vectors.label("rt_vblank_vector") # 0x40
              vectors.jump("rt_vblank_interrupt")
              vectors.bytes_of([0x00] * (0x48 - vectors.here))
              vectors.jump("rt_hblank_interrupt") # 0x48: the display's, raised as a line ends
              [0x50, 0x58, 0x60].each do |at|
                vectors.bytes_of(Array.new(at - vectors.here, 0x00))
                next vectors.jump("rt_timer_tick") if (clips || timer) && dark && at == Console::GBCHardware::TIMER_VECTOR
                next vectors.jump("rt_timer_alarm") if timer && at == Console::GBCHardware::TIMER_VECTOR
                next vectors.jump("rt_clip_tick") if clips && at == Console::GBCHardware::TIMER_VECTOR
                next vectors.jump("rt_dark_tick") if dark && at == Console::GBCHardware::TIMER_VECTOR

                vectors.reti
              end
              entry = SM83.new("entry", home: Console::GBCHardware::ENTRY)
              entry.nop
              entry.jump("rt_boot")
              [vectors.section, entry.section]
            end

            # The start-up routine, ending in a call to +main+. In a game that plays a recording
            # (+clips+), the timer is stopped and its interrupt switched on, for a clip to start.
            # +backdrop+ is the colour the screen shows before the game's first frame (Art#backdrop_at_power_on).
            # In a game that counts the frames its screen is off for (+memory+ where its count is,
            # Runtime::Frame#emit_dark_start), the count starts as the screen goes off.
            # +aside+ is a section of its own in a bank of the cartridge, for the part of the start-up
            # that #emit_memories_cleared writes, or nil to write it here.
            def emit(asm, main:, clips: false, backdrop: Art::BACKDROP, memory: nil, aside: nil)
              h = Console::GBCHardware
              dark = memory && Frame.dark?(memory)
              asm.label("rt_boot")
              asm.di
              asm.load(:sp, Memory::STACK_TOP)
              # Double speed: ask for it, then stop, which is when the processor changes speed.
              asm.load_high(:a, h::KEY1)
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_boot_fast")
              asm.load(:a, 0x30)
              asm.load_high(h::P1, :a)
              asm.load(:a, 0x01)
              asm.load_high(h::KEY1, :a)
              asm.stop
              asm.label("rt_boot_fast")
              asm.call("rt_display_off")
              Frame.emit_dark_start(asm, memory) if dark
              backdrop_written = backdrop != Art::BACKDROP
              emit_backdrop(asm, backdrop) if backdrop_written
              asm.load(:a, 1)
              asm.load_high(h::SVBK, :a)
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              if aside
                emit_jump_aside(asm)
                aside.label(ASIDE)
                emit_memories_cleared(aside, memory: memory, backdrop_written: backdrop_written)
                aside.jump(BACK)
                asm.label(BACK)
              else
                emit_memories_cleared(asm, memory: memory, backdrop_written: backdrop_written)
              end
              asm.load(:a, 1)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              # Sound on, both speakers at full, every voice to both.
              asm.load(:a, 0x80)
              asm.load_high(h::NR52, :a)
              asm.load(:a, 0x77)
              asm.load_high(h::NR50, :a)
              asm.load(:a, 0xFF)
              asm.load_high(h::NR51, :a)
              if dark
                # The timer goes on counting, so a count it has yet to take is left for it.
                Frame.emit_dark_to_memory(asm, memory)
                asm.load_high(:a, h::IF)
                asm.and_a(h::INT_TIMER)
              else
                asm.xor_a(:a)
              end
              asm.load_high(h::TAC, :a) if clips && !dark # a timer counting the dark frames counts on
              asm.load_high(h::IF, :a)
              asm.load(:a, clips || dark ? h::INT_VBLANK | h::INT_TIMER : h::INT_VBLANK)
              asm.load_high(h::IE, :a)
              asm.ei
              asm.call("rt_start")
              asm.call(main)
              asm.jump("rt_halt") # a game whose main routine ends has stopped, as one that halts has
            end

            # Where #emit_memories_cleared is, in a game that keeps it in a bank of the cartridge,
            # and where the start-up goes on after it.
            ASIDE = "rt_boot_aside"
            BACK = "rt_boot_memories_done"

            # A game with a request list has little room to spare in the part of the cartridge
            # always in view, and the start-up runs once, so most of it goes to a bank of the
            # cartridge there. The bank is left in view: the start-up puts bank 1 in view itself
            # before the game's code runs.
            #
            # Must be a jump there and a jump back, never a call: clearing work memory clears the
            # stack, and a return address with it.
            def emit_jump_aside(asm)
              asm.load_bank_of(:a, ASIDE)
              asm.load([Console::GBCHardware::MBC_ROM_BANK_LOW], :a)
              # JP written as its bytes: the linker takes a plain jump from here to code in a bank
              # for a mistake, and here the bank was just put in view.
              asm.data_bytes(0xC3)
              asm.data_words(ASIDE)
            end

            # Every memory cleared: work memory, quick memory, video memory and the colours, with
            # the sprite table's routine put in quick memory.
            def emit_memories_cleared(asm, memory:, backdrop_written:)
              h = Console::GBCHardware
              emit_work_memory_cleared(asm, banked_half: memory&.banked_half_used?)
              emit_sound_bank_cleared(asm, memory) if memory&.sound_bank_used?
              asm.load(:hl, Memory::QUICK_FIRST)
              asm.load(:bc, Memory::QUICK_END - Memory::QUICK_FIRST)
              asm.call("rt_clear")
              emit_video_memory_cleared(asm)
              emit_oam_dma_copy(asm)
              # Every colour of every list black, which is the interpreter's empty screen — but the
              # backdrop, where one was put first (#emit_backdrop), which is left as it is.
              [h::BCPS, h::OCPS].each do |select|
                skipped = backdrop_written && select == h::BCPS ? 2 : 0 # the first colour's two bytes
                asm.load(:a, 0x80 | skipped) # from the first, moving on after each byte
                asm.load_high(select, :a)
                asm.xor_a(:a)
                asm.load(:b, 64 - skipped)
                asm.label("rt_boot_black_#{select}")
                asm.load_high(select + 1, :a)
                asm.dec(:b)
                asm.jump_relative(:nz, "rt_boot_black_#{select}")
              end
            end

            # Bytes of work memory one turn of the clearing loop writes nought to.
            WORK_CLEARED_A_TURN = 16

            # Work memory cleared: the always-there half, and bank 1 for a game that keeps anything
            # there. The stack is in the first half, so this is done here and not by a call, whose
            # return address it would clear. A store that moves on (LD (HL+),A) takes two machine
            # cycles, the least any store to work memory takes (Pan Docs, CPU instruction set), so
            # the loop is sixteen of them to a test of its count: two and a quarter cycles a byte,
            # where a test after every byte took ten. B counts the turns of a 4K half, 256 of them
            # from nought, and C the halves.

            def emit_work_memory_cleared(asm, banked_half:)
              asm.load(:hl, Console::GBCHardware::WRAM0)
              asm.xor_a(:a)
              asm.load(:c, banked_half ? 2 : 1)
              asm.label("rt_boot_clear_half")
              asm.load(:b, :a)
              asm.label("rt_boot_clear_work")
              WORK_CLEARED_A_TURN.times { asm.load([:hli], :a) }
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_boot_clear_work")
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_boot_clear_half")
            end

            # The sound bank's places, cleared as work memory is. Only what is given out: clearing
            # the whole bank would hold up the first frame for bytes nothing reads.
            def emit_sound_bank_cleared(asm, memory)
              SoundBank.around(asm, memory) do
                asm.load(:hl, Memory::HIGH_START)
                asm.load(:bc, memory.sound_used)
                asm.call("rt_clear")
              end
            end

            # Video memory cleared, both banks, by the console's own copy (general-purpose DMA, HDMA1
            # to HDMA5) from the start of work memory, which is nought by now. The copy moves sixteen
            # bytes in 32 of the screen's cycles, which at double speed is sixteen of the
            # processor's, a cycle a byte, where a loop storing a byte at a time takes six (Pan Docs,
            # CGB Registers, VRAM DMA Transfers). Picture::GDMA_MOST_BLOCKS blocks at a time, so the
            # processor, stopped while each copy runs, misses no tick of a timer counting the frames
            # the screen is off.
            def emit_video_memory_cleared(asm)
              h = Console::GBCHardware
              blocks = Picture::GDMA_MOST_BLOCKS
              [1, 0].each do |bank|
                asm.load(:a, bank)
                asm.load_high(h::VBK, :a)
                # Must not use DE: it holds the frames counted so far in a game that counts them
                # (Frame#emit_dark_start).
                asm.load(:b, h::VRAM >> 8)
                asm.label("rt_boot_clear_video_#{bank}")
                asm.load(:a, h::WRAM0 >> 8)
                asm.load_high(h::HDMA1, :a)
                asm.xor_a(:a)
                asm.load_high(h::HDMA2, :a)
                asm.load_high(h::HDMA4, :a)
                asm.load(:a, :b)
                asm.load_high(h::HDMA3, :a)
                asm.load(:a, blocks - 1)
                asm.load_high(h::HDMA5, :a)
                asm.load(:a, :b)
                asm.add_a((blocks * 16) >> 8)
                asm.load(:b, :a)
                asm.cp_a((h::VRAM + h::VRAM_SIZE) >> 8)
                asm.jump_relative(:nz, "rt_boot_clear_video_#{bank}")
              end
            end

            # The screen before the game's first frame. The screen stays off until the first frame is
            # ready (#emit), and the emulator the tests play in shows a screen that is off in the
            # first colour of the first background list, whatever it holds at the moment each frame
            # ends. The art's lists put the backdrop there once they are copied in (Picture#emit_start),
            # which is what shows while the game sets itself up; before that, from the screen going
            # off to the copy, the boot's black would. So a game whose backdrop is not black has that
            # colour put there as the screen goes off, and the boot's black leaves it alone: a game
            # whose first screen comes in from white shows white from power-on, as the Color's own
            # games do. Black for even an instant between two writes is a black frame wherever a
            # frame happens to end there. Where the first list holds no screen's backdrop — a game
            # whose screens bring their own colours in, or one that only paints — the first
            # screen's is put there instead (Art#first_screen_backdrop).
            def emit_backdrop(asm, backdrop)
              h = Console::GBCHardware
              asm.load(:a, 0x80) # the first colour of the first list, moving on after each byte
              asm.load_high(h::BCPS, :a)
              asm.load(:a, backdrop & 0xFF)
              asm.load_high(h::BCPD, :a)
              asm.load(:a, backdrop >> 8)
              asm.load_high(h::BCPD, :a)
            end

            # The display off, which is only allowed during a vertical blank: wait for one first.
            def emit_display_off(asm)
              h = Console::GBCHardware
              asm.label("rt_display_off")
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              asm.ret(:z)
              asm.label("rt_display_off_wait")
              asm.load_high(:a, h::LY)
              asm.cp_a(144)
              asm.jump_relative(:c, "rt_display_off_wait")
              asm.xor_a(:a)
              asm.load_high(h::LCDC, :a)
              asm.ret
            end

            # The routine that fills the sprite table from its copy in work memory, put in quick
            # memory: write the copy's page to the DMA register, then wait the 160 cycles the copy
            # takes, during which only quick memory can be read.
            OAM_DMA_ROUTINE = [0x3E, Memory::SHADOW_OAM >> 8, # ld a, high(SHADOW_OAM)
                               0xE0, Console::GBCHardware::DMA & 0xFF, # ldh (DMA), a
                               0x3E, 40, # ld a, 40
                               0x3D, # dec a
                               0x20, 0xFD, # jr nz, -3
                               0xC9].freeze # ret

            def emit_oam_dma_copy(asm)
              asm.load(:hl, Memory::OAM_DMA)
              OAM_DMA_ROUTINE.each do |byte|
                asm.load(:a, byte)
                asm.load([:hli], :a)
              end
            end

            # HL..HL+BC = 0.
            def emit_clear(asm)
              asm.label("rt_clear")
              asm.inc(:b) # so the count runs down in two loops: C then B, as a pair would not
              asm.inc(:c)
              asm.xor_a(:a)
              asm.jump_relative("rt_clear_next")
              asm.label("rt_clear_loop")
              asm.load([:hli], :a)
              asm.label("rt_clear_next")
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_clear_loop")
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_clear_loop")
              asm.ret
            end
          end
        end
      end
    end
  end
end
