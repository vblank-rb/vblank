# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # FADES AND TINTS, THROUGH THE CARD'S PALETTE. A pixel of the picture is not a colour but the number
          # of one, and the card looks each number up in its palette as it draws. So the whole picture is
          # faded or tinted by changing the palette and not one pixel: every colour the game uses is moved
          # part of the way toward black, white or a colour of the game's, and the moved colours are sent to
          # the card. It is the walk every console with no blend does (Backends::PaletteWalk, which has the
          # rules), and on a PC it is the cheapest thing there is to do to a whole screen.
          #
          # A `fade` or `tint` only says what is asked for (rt_walk: toward what, the colour, how far in 256ths).
          # THE COLOURS ARE WORKED OUT AS THE PASS ENDS AND SENT AS THE RETRACE BEGINS: rt_walk_work, before the
          # wait, fills a list of the bytes the card wants, and rt_walk_send, beside the picture's own sending,
          # only hands them over, so the retrace is spent on nothing but the card. A palette changed while the
          # beam draws shows two palettes on one frame, and on an old card sparkles. Asked for again the same,
          # nothing is worked out: a game says `tint :red, hurt` on every pass, and on nearly every pass
          # nothing moved. No steps is the colours as they are, toward whatever.
          #
          # THE SUMS are the interpreter's, a channel of five bits at a time (Framebuffer#walked_toward and
          # #mixed): toward black a channel loses its share of itself, toward white it gains its share of what
          # it lacks, and toward a colour it is the two mixed, each share in 256ths. The card's channel is six
          # bits, so each answer is widened as the palette's colours were at the start (Runtime.dac_of).
          #
          # A `fade ..., by:` or `back_by:` counts a channel's 31 steps in place of a share
          # (PaletteWalk's four other kinds, Framebuffer#walked_by_channel): `by:` adds or takes
          # away the steps and stops at the end, `back_by:` holds the channel to a ceiling or a
          # floor. It is the same walk with less to work out for each channel, since there is
          # nothing to multiply. The card does no sum on its palette, so the colours are worked out
          # here as for any fade.
          #
          # The game's colours are kept beside the code as it is assembled (rt_palette, a word each of fifteen
          # bits), since the card's own palette cannot be read back as what the game named once it has moved.
          #
          # ## A palette for each scene
          #
          # A game with more colours than the card shows at once keeps several lists here,
          # the one it starts with and then one for each scene (Lowering::ScenePalettes). A
          # scene arriving puts its list's place in PALETTE_ASKED, and the colours are worked
          # out again from that list, faded or tinted as the last one was, and sent with the
          # scene's first picture.
          module Fades
            ASKED = "rt walk asked" # toward, colour, steps: a word each
            SENT = "rt walk sent" # the same three, as the card's palette was last worked out from
            LEFT = "rt walk left" # colours still to work out, while they are
            # The card's bytes for every colour, three a colour, and how many are waiting to be sent (none, or all).
            BYTES = "rt walk bytes"
            WAITING = "rt walk waiting"
            MOST_COLORS = 256
            # Where the list of colours asked for starts, in bytes from rt_palette, and the one
            # the card's colours were last worked out from: of a game with a palette for each
            # scene.
            PALETTE_ASKED = "rt walk palette asked"
            PALETTE_SENT = "rt walk palette sent"
            TOWARD = 0
            COLOR = 4
            STEPS = 8
            WALK_BYTES = 12
            # What a fade by a channel's steps does to every channel, a word each (rt_walk_bounds).
            MOVE = "rt walk move"
            SPAN = "rt walk span"
            OUT = "rt walk out"
            LIFT = "rt walk lift"

            module_function

            def reserve(memory, channel_fades: false)
              memory.reserve(ASKED, WALK_BYTES)
              memory.reserve(SENT, WALK_BYTES)
              memory.reserve(LEFT, 4)
              memory.reserve(WAITING, 4)
              memory.reserve(BYTES, MOST_COLORS * 3)
              [MOVE, SPAN, OUT, LIFT].each { |name| memory.reserve(name, 2) } if channel_fades
            end

            def reserve_palette_pick(memory)
              memory.reserve(PALETTE_ASKED, 4)
              memory.reserve(PALETTE_SENT, 4)
            end

            # What PALETTE_ASKED holds for the list +number+, from 0, of those after the one
            # the game starts with, in lists of +colors+.
            def palette_offset(number, colors:) = (number + 1) * colors * 2

            # +palettes+ is one list of the game's colours, or one for each scene after the one
            # the game starts with, all of one length. +channel_fades+ for a game that fades by
            # steps of a channel; another game's channel routine is built with no test for it.
            def emit(asm, memory, palettes, channel_fades: false)
              emit_ask(asm, memory)
              several = palettes.size > 1
              emit_work(asm, memory, palettes.first.size, channel_fades: channel_fades, picks: several)
              emit_send(asm, memory)
              emit_channel(asm, memory, channel_fades)
              asm.label("rt_palette")
              palettes.each { |palette| palette.each { |color| asm.word(color) } }
            end

            # rt_walk: a walk asked for. The steps in EAX, held to their range already; toward what in ECX and
            # the colour in EDX. Nothing is worked out here.
            def emit_ask(asm, memory)
              asked = ->(part) { X86.mem(nil, memory[ASKED] + part, size: 32) }
              asm.label("rt_walk")
              asm.mov(asked.call(STEPS), :eax)
              asm.mov(asked.call(TOWARD), :ecx)
              asm.mov(asked.call(COLOR), :edx)
              asm.ret
            end

            # rt_walk_work: the card's bytes worked out from what is asked, if what is asked is
            # not what they were last worked out from, and left waiting to be sent. +picks+
            # where a scene picks the list of colours, which is one of the things asked.
            # Changes EAX, EBX, ECX and EDX.
            def emit_work(asm, memory, colors, channel_fades:, picks:)
              asked = ->(part) { X86.mem(nil, memory[ASKED] + part, size: 32) }
              sent = ->(part) { X86.mem(nil, memory[SENT] + part, size: 32) }
              list_asked = X86.mem(nil, memory[PALETTE_ASKED], size: 32) if picks
              list_sent = X86.mem(nil, memory[PALETTE_SENT], size: 32) if picks
              left = X86.mem(nil, memory[LEFT], size: 16)
              asm.label("rt_walk_work")
              asm.mov(:eax, asked.call(STEPS))
              asm.mov(:ebx, asked.call(TOWARD))
              asm.mov(:ecx, asked.call(COLOR))
              asm.test(:eax, :eax)
              asm.jne("rt_walk_some")
              asm.xor(:ebx, :ebx) # no steps is one state, whatever it was toward
              asm.xor(:ecx, :ecx)
              asm.label("rt_walk_some")
              asm.cmp(:eax, sent.call(STEPS))
              asm.jne("rt_walk_changed")
              asm.cmp(:ebx, sent.call(TOWARD))
              asm.jne("rt_walk_changed")
              asm.cmp(:ecx, sent.call(COLOR))
              if picks
                asm.jne("rt_walk_changed")
                asm.mov(:edx, list_asked)
                asm.cmp(:edx, list_sent)
              end
              asm.je("rt_walk_worked")
              asm.label("rt_walk_changed")
              if picks
                asm.mov(:edx, list_asked)
                asm.mov(list_sent, :edx)
              end
              asm.mov(sent.call(STEPS), :eax)
              asm.mov(sent.call(TOWARD), :ebx)
              asm.mov(sent.call(COLOR), :ecx)
              asm.call("rt_walk_bounds") if channel_fades
              asm.push(:si)
              asm.push(:di)
              asm.push(:bp)
              asm.mov(left, colors)
              # A flat build holds the palette's place whole in EBX and the next byte's in EDX, since the table is in
              # the code and the code can be more than 64K; the places are 32 bits wide through the pushes and the swaps.
              wide = asm.flat?
              place = wide ? :ebx : :bx
              next_byte = wide ? :edx : :dx
              asm.mov_offset(:bx, "rt_palette")
              list_start = X86.mem(nil, memory[PALETTE_ASKED], size: wide ? 32 : 16) if picks
              asm.add(place, list_start) if picks
              asm.mov(next_byte, memory[BYTES]) # where the next byte goes, kept on the stack while a channel is worked out
              asm.label("rt_walk_color")
              asm.mov(:si, X86.mem(place, 0, seg: :cs))
              asm.mov(:di, X86.mem(nil, memory[SENT] + COLOR, size: 16))
              3.times do
                asm.push(next_byte)
                asm.call("rt_walk_channel")
                asm.pop(next_byte)
                asm.xchg(place, next_byte)
                asm.mov(X86.mem(place, 0), :al)
                asm.inc(place)
                asm.xchg(place, next_byte)
                asm.shr(:si, 5)
                asm.shr(:di, 5)
              end
              asm.add(place, 2)
              asm.dec(left)
              asm.jne("rt_walk_color")
              asm.mov(X86.mem(nil, memory[WAITING], size: 16), colors * 3)
              asm.pop(:bp)
              asm.pop(:di)
              asm.pop(:si)
              asm.label("rt_walk_worked")
              asm.ret
            end

            # rt_walk_send: the bytes waiting, if any, sent to the card from its first colour on (the card
            # moves to the next colour after each three). Changes AX, CX and DX.
            def emit_send(asm, memory)
              h = Console::DOSHardware
              waiting = X86.mem(nil, memory[WAITING], size: 16)
              asm.label("rt_walk_send")
              asm.mov(:cx, waiting)
              asm.test(:cx, :cx)
              asm.je("rt_walk_sent")
              asm.mov(waiting, 0)
              asm.mov(:dx, h::DAC_WRITE_INDEX)
              asm.xor(:al, :al)
              asm.out_to_dx(:al)
              asm.inc(:dx)
              asm.push(:si)
              asm.mov(:si, memory[BYTES])
              asm.outs_bytes
              asm.pop(:si)
              asm.label("rt_walk_sent")
              asm.ret
            end

            # rt_walk_channel: AL = the card's six bits for the channel in the low five bits of SI, walked as
            # the walk sent says, toward the channel in the low five bits of DI where it is toward a colour.
            # Changes AX, CX, DX and BP.
            def emit_channel(asm, memory, channel_fades)
              sent = ->(part) { X86.mem(nil, memory[SENT] + part, size: 16) }
              asm.label("rt_walk_channel")
              asm.mov(:ax, :si)
              asm.and(:ax, 31)
              asm.mov(:cx, sent.call(STEPS))
              asm.mov(:bp, :ax)
              if channel_fades
                asm.cmp(sent.call(TOWARD), PaletteWalk::TOWARD_BLACK_BY)
                asm.jae("rt_walk_channel_counted")
              end
              asm.cmp(sent.call(TOWARD), PaletteWalk::TOWARD_WHITE)
              asm.je("rt_walk_channel_white")
              asm.ja("rt_walk_channel_color")
              # Toward black: less its share of itself.
              asm.mul(:cx)
              asm.shr(:ax, 8)
              asm.sub(:bp, :ax)
              asm.mov(:ax, :bp)
              asm.jmp("rt_walk_channel_widen")
              asm.label("rt_walk_channel_white")
              # Toward white: more by its share of what it lacks.
              asm.mov(:ax, 31)
              asm.sub(:ax, :bp)
              asm.mul(:cx)
              asm.shr(:ax, 8)
              asm.add(:ax, :bp)
              asm.jmp("rt_walk_channel_widen")
              asm.label("rt_walk_channel_color")
              # Toward a colour: what is kept of it, and the colour's share, the two adding to 256.
              asm.mov(:bp, FadeSteps::WALK)
              asm.sub(:bp, :cx)
              asm.mul(:bp)
              asm.mov(:bp, :ax)
              asm.mov(:ax, :di)
              asm.and(:ax, 31)
              asm.mul(:cx)
              asm.add(:ax, :bp)
              asm.shr(:ax, 8)
              asm.label("rt_walk_channel_widen")
              emit_widen(asm)
              return unless channel_fades

              emit_counted_channel(asm, memory)
              emit_bounds(asm, memory)
            end

            # rt_walk_bounds: what a counted fade does to every channel, worked out once for the
            # walk. Each channel c is moved (MOVE); where that leaves nought to SPAN, read with no
            # sign so that one compare finds both ends, it is OUT instead; then LIFT is added. EAX
            # is how many of the 31 steps it has faded, n (PaletteWalk::ChannelWalk#steps), EBX the
            # walk's kind.
            #
            #                                              MOVE  SPAN     OUT      LIFT
            #   by: toward black        max(0, c - n)       -n   31       0        0
            #   by: toward white        min(31, c + n)       n   31       31       0
            #   back_by: from black     min(c, 31 - n)       0   31 - n   31 - n   0
            #   back_by: from white     max(c, n)           -n   31       0        n
            #
            # Changes CX and DX.
            def emit_bounds(asm, memory)
              steps = Graphics::Color::CHANNEL_STEPS
              store = ->(name, value) { asm.mov(X86.mem(nil, memory[name], size: 16), value) }
              asm.label("rt_walk_bounds")
              asm.cmp(:ebx, PaletteWalk::TOWARD_BLACK_BY)
              asm.jb("rt_walk_bounds_done")
              asm.mov(:dx, :ax)
              asm.cmp(:ebx, PaletteWalk::TOWARD_WHITE_BACK_BY)
              asm.je("rt_walk_bounds_back_white")
              asm.cmp(:ebx, PaletteWalk::TOWARD_WHITE_BY)
              asm.je("rt_walk_bounds_by_white")
              asm.ja("rt_walk_bounds_back_black")
              asm.neg(:dx) # by: toward black
              store.call(MOVE, :dx)
              store.call(SPAN, steps)
              store.call(OUT, 0)
              store.call(LIFT, 0)
              asm.ret
              asm.label("rt_walk_bounds_by_white")
              store.call(MOVE, :dx)
              store.call(SPAN, steps)
              store.call(OUT, steps)
              store.call(LIFT, 0)
              asm.ret
              asm.label("rt_walk_bounds_back_black")
              asm.mov(:cx, steps)
              asm.sub(:cx, :dx)
              store.call(MOVE, 0)
              store.call(SPAN, :cx)
              store.call(OUT, :cx)
              store.call(LIFT, 0)
              asm.ret
              asm.label("rt_walk_bounds_back_white")
              store.call(LIFT, :dx)
              asm.neg(:dx)
              store.call(MOVE, :dx)
              store.call(SPAN, steps)
              store.call(OUT, 0)
              asm.label("rt_walk_bounds_done")
              asm.ret
            end

            # The channel in AX moved and held as rt_walk_bounds worked out, then widened here
            # rather than by a jump to the other kinds' widening, one instruction fewer a channel.
            def emit_counted_channel(asm, memory)
              word = ->(name) { X86.mem(nil, memory[name], size: 16) }
              asm.label("rt_walk_channel_counted")
              asm.add(:ax, word.call(MOVE))
              asm.cmp(:ax, word.call(SPAN))
              asm.jbe("rt_walk_channel_inside")
              asm.mov(:ax, word.call(OUT))
              asm.label("rt_walk_channel_inside")
              asm.add(:ax, word.call(LIFT))
              emit_widen(asm)
            end

            # Five bits in AL to the card's six, the top bit again at the bottom, and back.
            def emit_widen(asm)
              asm.mov(:ah, :al)
              asm.shl(:al, 1)
              asm.shr(:ah, 4)
              asm.or(:al, :ah)
              asm.ret
            end
          end
        end
      end
    end
  end
end
