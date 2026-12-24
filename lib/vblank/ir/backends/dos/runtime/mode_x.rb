# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # MODE X: 320 x 240 in 256 colours, the screen Michael Abrash described in 1991 and most DOS action
          # games after it used. It is what a console's game wants of a PC: its pixels are square (the plain
          # mode's 200 rows are stretched over the same glass, so its pixels are taller than wide), and it is
          # drawn sixty times a second, where the plain mode is seventy.
          #
          # NO BIOS CALL SETS IT. It is the plain mode with the card's own registers changed after
          # (#emit_mode_registers): the card told to stop "chaining" its four planes of memory, and its timing set to
          # 480 lines, each drawn twice. Abrash's list of register values is used as he gave it.
          #
          # THE CARD'S MEMORY IS IN FOUR PLANES. A VGA card has 256K, more than the 64K the processor sees at
          # A000h, and it shows through that window whichever of four planes are switched on. In the plain
          # mode the card hides this (pixel n is in plane n mod 4, and it switches as you go). Unchained, the
          # program picks the planes itself, with a mask written to the sequencer: pixel column c of a row is
          # in plane (c mod 4), at byte (row x 80 + c / 4) of the window. So the picture is sent a plane at a
          # time (#emit_show_picture): the mask set once, then every fourth pixel of each changed row, starting at
          # the plane's own column, written to consecutive bytes of the window. Four passes of a quarter of
          # the pixels each.
          #
          # The game still draws into its own picture in ordinary memory, a byte a pixel, a row
          # after a row, and only this copy knows about planes. The picture is more than a segment
          # holds (Rows), so it is a 32-bit program's, and this copy reaches it by 32 bits of
          # offset.
          module ModeX
            SEQUENCER = Console::DOSHardware::SEQUENCER_INDEX
            MISC_OUTPUT = 0x3C2
            CRTC = 0x3D4
            MEMORY_MODE = 4
            UNCHAINED = 0x06
            RESET = 0
            WRITE_PROTECT = 0x11 # the CRTC register whose top bit locks the timing registers
            # The 480-line dot clock and sync, and the CRTC's registers for 240 rows each drawn twice, each as
            # (value << 8) | register, in Abrash's order.
            TIMING_480_LINES = 0xE3
            CRTC_VALUES = [0x0D06, 0x3E07, 0x4109, 0xEA10, 0xAC11, 0xDF12, 0x0014, 0xE715, 0x0616, 0xE317].freeze
            PLANES = 4
            # How many of a plane's pixels one write sends.
            PIXELS_A_WRITE = 4

            # What the copy keeps while DS is at a row of the picture: rows left, the first row's paragraphs
            # into the picture, and where it goes in the window.
            ROWS = "rt mode x rows"
            FROM = "rt mode x from"
            TO = "rt mode x to"
            WORDS = [ROWS, FROM, TO].freeze

            module_function

            def reserve(memory) = WORDS.each { |name| memory.reserve(name, 4) }

            # The card set to Mode X, after the BIOS has set the plain mode, and its four planes cleared.
            # Changes AX, CX, DX, DI and ES.
            def emit_mode_registers(asm)
              word_to = lambda do |port, word|
                asm.mov(:dx, port)
                asm.mov(:ax, word)
                asm.out_to_dx(:ax)
              end
              word_to.call(SEQUENCER, (UNCHAINED << 8) | MEMORY_MODE)
              word_to.call(SEQUENCER, 0x0100 | RESET) # hold the sequencer still while the dot clock changes
              asm.mov(:dx, MISC_OUTPUT)
              asm.mov(:al, TIMING_480_LINES)
              asm.out_to_dx(:al)
              word_to.call(SEQUENCER, 0x0300 | RESET)
              asm.mov(:dx, CRTC)
              asm.mov(:al, WRITE_PROTECT)
              asm.out_to_dx(:al)
              asm.inc(:dx)
              asm.in_from_dx(:al)
              asm.and(:al, 0x7F)
              asm.out_to_dx(:al)
              CRTC_VALUES.each { |word| word_to.call(CRTC, word) }
              word_to.call(SEQUENCER, 0x0F00 | Console::DOSHardware::MAP_MASK) # all four planes, to clear them at once
              asm.mov(:ax, VIDEO)
              asm.mov(:es, :ax)
              asm.xor(:di, :di)
              asm.xor(:ax, :ax)
              asm.mov(:cx, 0x8000)
              asm.stos(16, rep: true)
            end

            # rt_show_picture for Mode X: the rows that changed, sent to the card a plane at a time from the
            # picture +shown+ (a segment's name), and none marked as changed after. Changes AX, CX and DX.
            def emit_show_picture(asm, memory, shown)
              screen = memory.screen
              top = X86.mem(nil, memory[Frame::CHANGED_TOP], size: 16)
              bottom = X86.mem(nil, memory[Frame::CHANGED_BOTTOM], size: 16)
              kept = ->(name) { X86.mem(nil, memory[name], size: 32) }
              asm.label("rt_show_picture")
              asm.movzx(:eax, bottom)
              asm.movzx(:ecx, top)
              asm.sub(:eax, :ecx)
              asm.jbe("rt_show_picture_done")
              asm.mov(kept.call(ROWS), :eax)
              asm.mov(:eax, screen.width)
              asm.imul(:eax, :ecx)
              asm.mov(kept.call(FROM), :eax)
              asm.mov(:eax, screen.width / PLANES)
              asm.imul(:eax, :ecx)
              asm.mov(kept.call(TO), :eax)
              asm.mov(top, screen.height)
              asm.mov(bottom, 0)
              asm.push(:ds)
              asm.push(:es)
              asm.push(:ebx)
              asm.push(:esi)
              asm.push(:edi)
              asm.mov_segment(:eax, :video)
              asm.mov(:es, :eax)
              asm.mov_segment(:eax, shown)
              asm.mov(:ds, :eax) # the picture whole, from its first row
              PLANES.times { |plane| emit_show_plane(asm, memory, plane) }
              asm.pop(:edi)
              asm.pop(:esi)
              asm.pop(:ebx)
              asm.pop(:es)
              asm.pop(:ds)
              asm.label("rt_show_picture_done")
              asm.ret
            end

            # One plane of the rows: ESI the row's place in the picture, EDI where it goes in the
            # window, EBX the rows left. Four pixels of the plane are gathered in EAX and written at
            # once, which needs no prefix, and the row is written out, an instruction for each read
            # with its column in it: a loop would count and add for every write, and this is the
            # slowest thing a pass does. What was kept is read through SS, since DS is at the
            # picture.
            def emit_show_plane(asm, memory, plane)
              screen = memory.screen
              kept = ->(name) { X86.mem(nil, memory[name], seg: :ss, size: 32, wide: true) }
              pixel = ->(column) { X86.mem(:esi, column) }
              asm.mov(:dx, SEQUENCER)
              asm.mov(:ax, ((1 << plane) << 8) | Console::DOSHardware::MAP_MASK)
              asm.out_to_dx(:ax)
              asm.mov(:esi, kept.call(FROM))
              asm.mov(:edi, kept.call(TO))
              asm.mov(:ebx, kept.call(ROWS))
              asm.label("rt_show_plane_#{plane}_row")
              plane.step(screen.width - 1, PLANES * PIXELS_A_WRITE) do |column|
                asm.mov(:al, pixel.call(column + (2 * PLANES)))
                asm.mov(:ah, pixel.call(column + (3 * PLANES)))
                asm.shl(:eax, 16)
                asm.mov(:al, pixel.call(column))
                asm.mov(:ah, pixel.call(column + PLANES))
                asm.stos(32, wide: true)
              end
              asm.add(:esi, screen.width)
              asm.dec(:ebx)
              asm.jne("rt_show_plane_#{plane}_row")
              asm.label("rt_show_plane_#{plane}_sent")
            end
          end
        end
      end
    end
  end
end
