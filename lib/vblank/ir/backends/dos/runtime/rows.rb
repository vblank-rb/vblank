# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # A PICTURE BIGGER THAN A SEGMENT. A routine that names a pixel by 16 bits of offset
          # reaches 64K past a segment's start and no further. The plain screen's picture, 320 x
          # 200, is 64,000 bytes, so a pixel is at offset (row x 320 + column). A 320 x 240 picture
          # is 76,800.
          #
          # So each ROW of such a picture has a segment of its own. It is a 32-bit program's picture
          # (only one reaches past 64K), where a segment register holds a selector of the GDT: the
          # rows' descriptors sit one after the other there (Runtime::Flat.emit_tables), each with
          # the row's first byte as its base, so row r's selector is the first row's plus 8 x r, and
          # its pixel in column c is at offset c. The first row's descriptor has no limit, so code
          # that names a pixel by 32 bits of offset reaches the whole picture through it.
          #
          # The routines written the 16-bit way work a row at a time, so each asks here for a row's
          # start (#emit_row_start) and for the next row (#emit_next_row). For a picture one segment
          # holds these are the sums they always were, with ES left at the picture; for a bigger one
          # they move ES, and the picture drawing goes to is kept in a word of memory
          # (DRAWN_PICTURE), since ES no longer says where it starts.
          #
          # LOADING A SELECTOR THE TABLE DOES NOT HAVE IS A FAULT, whether or not anything is then
          # read through it. So a row asked for off the picture, as a sprite far off the screen
          # asks, is given the first row's selector (#emit_row_selector), and each picture has one
          # spare descriptor after its last row, which a move down a row from there lands on.
          # Nothing is read or written for a row that is off the picture.
          #
          # SO FOR SUCH A PICTURE ES IS NOBODY'S TO KEEP: every drawing routine leaves it at the
          # last row it drew in, and each works its row out from DRAWN_PICTURE afresh. A routine
          # that points ES somewhere else has nothing to put back there; one that draws into another
          # picture keeps and puts back DRAWN_PICTURE (#emit_push_picture_segment).
          module Rows
            SEGMENT_BYTES = Console::DOSHardware::SEGMENT_SIZE
            # How far apart the selectors of two rows are: a descriptor is eight bytes of the table.
            SELECTOR_STEP = 8
            SELECTOR_SHIFT = 3
            # The selector of the first row of the picture drawing goes to.
            DRAWN_PICTURE = "rt drawn picture"

            module_function

            def reserve(memory)
              memory.reserve(DRAWN_PICTURE, 4) if apart?(memory.screen)
            end

            # Whether +screen+'s picture is more than a segment holds, and so is addressed a row a segment.
            def apart?(screen) = screen.pixels > SEGMENT_BYTES

            # How many paragraphs of memory the whole picture takes: a whole segment for one a
            # segment holds, as it always was.
            def picture_paragraphs(screen) = apart?(screen) ? (screen.pixels + 15) / 16 : SEGMENT_BYTES / 16

            # The picture drawing goes to from here on: the segment +segment+ names. Changes AX.
            def emit_picture_segment(asm, memory, segment)
              asm.mov_segment(:ax, segment)
              asm.mov(:es, :ax)
              asm.mov(drawn(memory), :ax) if apart?(memory.screen)
            end

            # The picture drawing goes to kept on the stack, and put back from it. Both change AX
            # where the picture is in rows.
            def emit_push_picture_segment(asm, memory)
              asm.push(:es)
              return unless apart?(memory.screen)

              asm.mov(:ax, drawn(memory))
              asm.push(:ax)
            end

            def emit_pop_picture_segment(asm, memory)
              if apart?(memory.screen)
                asm.pop(:ax)
                asm.mov(drawn(memory), :ax)
              end
              asm.pop(:es)
            end

            # ES at the start of the picture drawing goes to, for code that names its pixels by 32
            # bits of offset. Nothing for a picture one segment holds, where ES is there already.
            def emit_picture_start(asm, memory)
              asm.mov(:es, drawn(memory)) if apart?(memory.screen)
            end

            # ES:DI at the start of the row whose number is in +row+ (a 32-bit register, not EAX).
            # Changes EAX.
            def emit_row_start(asm, memory, row)
              screen = memory.screen
              if apart?(screen)
                asm.mov(:eax, row)
                asm.call("rt_row_selector")
                asm.mov(:es, :ax)
                asm.xor(:di, :di)
              else
                asm.mov(:eax, screen.width)
                asm.imul(:eax, row)
                asm.mov(:di, :ax)
              end
            end

            # rt_row_selector, for a picture in rows: AX the selector of the row whose number is in
            # EAX, of the picture drawing goes to; the first row's for a number off the picture.
            def emit_row_selector(asm, memory)
              return unless apart?(memory.screen)

              asm.label("rt_row_selector")
              asm.cmp(:eax, memory.screen.height) # as a number with no sign: one below nought is past it too
              asm.jb("rt_row_selector_of")
              asm.xor(:eax, :eax)
              asm.label("rt_row_selector_of")
              asm.shl(:eax, SELECTOR_SHIFT)
              asm.add(:ax, drawn(memory))
              asm.ret
            end

            # ES:DI moved down a row, from wherever in a row it points. Changes AX for a picture in rows.
            def emit_next_row(asm, screen)
              return asm.add(:di, screen.width) unless apart?(screen)

              asm.mov(:ax, :es)
              asm.add(:ax, SELECTOR_STEP)
              asm.mov(:es, :ax)
            end

            # The whole picture drawing goes to filled with EAX, four pixels' worth of one palette entry.
            # +tag+ names the routine doing it, for its labels. Changes CX and DI.
            def emit_fill_picture(asm, memory, tag)
              screen = memory.screen
              unless apart?(screen)
                asm.xor(:di, :di)
                asm.mov(:cx, screen.pixels / 4)
                return asm.stos(32, rep: true)
              end

              emit_picture_start(asm, memory)
              asm.xor(:edi, :edi)
              asm.mov(:ecx, screen.pixels / 4)
              asm.stos(32, rep: true, wide: true)
              asm.xor(:edi, :edi) # so the upper half is nought for whoever names a place by DI next
            end

            # The word DRAWN_PICTURE, read through SS, which is at the program's numbers whatever DS
            # is.
            def drawn(memory) = X86.mem(nil, memory[DRAWN_PICTURE], seg: :ss, size: 16)
            private_class_method :drawn
          end
        end
      end
    end
  end
end
