# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # THE ADLIB, written to by the program. An AdLib card is a Yamaha OPL2 chip at ports 388h (which
          # register) and 389h (what to put in it). A program writes the register's number to the first and
          # the value to the second, and the chip cannot take another write at once: the address needs about
          # 3.3 microseconds and the data about 23 before the next. A PC has no clock a program can wait on
          # that short a time, so the usual way is to read the port again and again, each read taking about a
          # microsecond (rt_opl_write).
          #
          # The notes themselves are chip registers, which the lowering works out as the game is built
          # (Backends::DOS::ChipWrites) and writes as plain stores here, one routine call for each. What the
          # chip cannot do for itself is a fade: its envelope steps by its own rates, not by the 64ths of a
          # second a game's sound effect fades by, so the program lowers the loudness a step at a time as the
          # frames go by (rt_sound_frames, called as each wait ends with the frames the pass took).
          #
          # THE SOUND LOG is the program's own account of the sounds it made, in numbers: each sound the game
          # makes adds the number of its entry (the lowering's list of the interpreter's log entries) to a
          # ring of words, and a reader of the running program turns each back into the interpreter's own
          # words (Lowering::Sound#sound_entries). A pass that logs more than LOG_LENGTH sounds is refused
          # by the reader, as a console's is.
          module Sound
            # How many sounds the log holds at once, a power of two.
            LOG_LENGTH = 256

            LOGGED = "rt sound logged" # how many sounds were logged in all
            LOG = "rt sound log" # the numbers of the last LOG_LENGTH, a word each
            # The voice that plays a beep: the volume it is at now, 0 to 15; how many 64ths of a second each
            # step of its fade takes (0 for no fade); the 64ths-of-a-frame count toward the next step
            # (WORDS, below); and the byte that lets its key go, which holds its pitch's top bits.
            FADE_VOLUME = "rt sound fade volume"
            FADE_STEP = "rt sound fade step"
            FADE_COUNT = "rt sound fade count"
            FADE_OFF = "rt sound fade off"
            # The carrier's level register for each volume, a word each (OPL2.level_for).
            LEVELS = "rt sound levels"

            WORDS = [LOGGED, FADE_VOLUME, FADE_STEP, FADE_COUNT, FADE_OFF].freeze
            VOLUMES = 16

            # What a reader of the running program asks for.
            PLACES = [LOGGED, LOG].freeze

            def self.reserve(memory)
              WORDS.each { |name| memory.reserve(name, 4) }
              memory.reserve(LOG, LOG_LENGTH * 2)
              memory.reserve(LEVELS, VOLUMES * 4)
            end

            # The levels table, set as the program starts: [place, number] for each.
            def self.starts(memory)
              Array.new(VOLUMES) { |volume| [memory[LEVELS] + (volume * 4), VBlank::Audio::OPL2.level_for(volume)] }
            end

            # Each step of a fade takes this many 64ths of a second per +step+; a step counts as many of
            # the frame's own cycles (the card's dot clock) as the frame holds 64ths: see #emit_frame_step.
            SIXTY_FOURTHS = 64

            def self.emit(asm, memory)
              at = ->(name) { X86.mem(nil, memory[name], size: 32) }
              emit_opl_write(asm)
              emit_log(asm, memory, at)
              emit_fade_start(asm, at)
              emit_frames(asm, memory, at)
            end

            # rt_opl_write: AL = the register, BL = the value. Changes nothing else.
            def self.emit_opl_write(asm)
              asm.label("rt_opl_write")
              asm.push(:eax)
              asm.push(:ecx)
              asm.push(:edx)
              asm.mov(:dx, Console::DOSHardware::ADLIB_REGISTER)
              asm.out_to_dx(:al)
              asm.mov(:cx, ADDRESS_DELAY_READS)
              asm.label("rt_opl_address_delay")
              asm.in_from_dx(:al)
              asm.dec(:cx)
              asm.jne("rt_opl_address_delay")
              asm.inc(:dx)
              asm.mov(:al, :bl)
              asm.out_to_dx(:al)
              asm.mov(:cx, DATA_DELAY_READS)
              asm.label("rt_opl_data_delay")
              asm.in_from_dx(:al)
              asm.dec(:cx)
              asm.jne("rt_opl_data_delay")
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:eax)
              asm.ret
            end

            # Reads of the port after each write: about 6 for the 3.3 microseconds and 35 for the 23.
            ADDRESS_DELAY_READS = 6
            DATA_DELAY_READS = 35

            # rt_sound_log: AX = the number of the sound's entry, added to the log. Changes nothing else.
            def self.emit_log(asm, memory, at)
              asm.label("rt_sound_log")
              asm.push(:ebx)
              asm.mov(:ebx, at.call(LOGGED))
              asm.and(:ebx, LOG_LENGTH - 1)
              asm.shl(:ebx, 1)
              asm.mov(X86.mem(:bx, memory[LOG], size: 16), :ax)
              asm.inc(at.call(LOGGED))
              asm.pop(:ebx)
              asm.ret
            end

            # rt_sound_fade_start: EAX = the volume the voice starts at, ECX = how many 64ths of a second
            # each step of its fade takes (nought for none), EDX = the byte that lets its key go. The fade
            # counts from nought.
            def self.emit_fade_start(asm, at)
              asm.label("rt_sound_fade_start")
              asm.mov(at.call(FADE_VOLUME), :eax)
              asm.mov(at.call(FADE_STEP), :ecx)
              asm.mov(at.call(FADE_OFF), :edx)
              asm.mov(at.call(FADE_COUNT), 0)
              asm.ret
            end

            # rt_sound_frames: ECX = the frames a pass took, each moving every fade on. Changes nothing.
            #
            # A step takes FADE_STEP 64ths of a second, and a second is as many cycles of the card's clock
            # as it counts (Screen#cycles_a_second), a frame as many as it holds. So each frame adds 64
            # frames' worth of cycles to a count, and the loudness falls by one each time the count passes
            # FADE_STEP seconds' worth of cycles: whole numbers all the way, however the frame's length and
            # the second's divide. When it reaches nothing the voice's key is let go.
            def self.emit_frames(asm, memory, at)
              asm.label("rt_sound_frames")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.label("rt_sound_frame_next")
              asm.test(:ecx, :ecx)
              asm.je("rt_sound_frames_done")
              asm.dec(:ecx)
              asm.mov(:edx, at.call(FADE_STEP))
              asm.test(:edx, :edx)
              asm.je("rt_sound_frame_next")
              asm.cmp(at.call(FADE_VOLUME), 0)
              asm.je("rt_sound_frame_next")
              asm.mov(:eax, at.call(FADE_COUNT))
              asm.add(:eax, SIXTY_FOURTHS * memory.screen.cycles_a_frame)
              asm.mov(:ebx, memory.screen.cycles_a_second)
              asm.imul(:edx, :ebx) # the cycles one step takes
              asm.cmp(:eax, :edx)
              asm.jb("rt_sound_frame_counted")
              asm.sub(:eax, :edx)
              asm.mov(at.call(FADE_COUNT), :eax)
              asm.dec(at.call(FADE_VOLUME))
              asm.mov(:ebx, at.call(FADE_VOLUME))
              asm.test(:ebx, :ebx)
              asm.je("rt_sound_frame_off")
              asm.shl(:ebx, 2)
              asm.mov(:bl, X86.mem(:bx, memory[LEVELS], size: 8)) # the level, a byte of its word
              asm.mov(:al, 0x40 + ChipWrites::CARRIER)
              asm.call("rt_opl_write")
              asm.jmp("rt_sound_frame_next")
              asm.label("rt_sound_frame_off")
              asm.mov(:bl, X86.mem(nil, memory[FADE_OFF], size: 8))
              asm.mov(:al, ChipWrites::KEY_REGISTER)
              asm.call("rt_opl_write")
              asm.jmp("rt_sound_frame_next")
              asm.label("rt_sound_frame_counted")
              asm.mov(at.call(FADE_COUNT), :eax)
              asm.jmp("rt_sound_frame_next")
              asm.label("rt_sound_frames_done")
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.ret
            end
          end
        end
      end
    end
  end
end
