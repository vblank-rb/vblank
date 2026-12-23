# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # The AdLib, written to by the program.
          #
          # An AdLib card is a Yamaha OPL2 chip at ports 388h (which register) and 389h (what to put in it).
          # A program writes the register's number to the first and the value to the second, and the chip
          # cannot take another write at once: the address needs about 3.3 microseconds and the data about 23
          # before the next. A PC has no clock a program can wait on that short a time, so the AdLib
          # programming guide has a program read the status port (388h) again and again, each read taking
          # about a microsecond (rt_opl_write).
          #
          # The notes themselves are chip registers, which the lowering works out as the game is built
          # (Backends::DOS::ChipWrites) and writes as plain stores here, one routine call for each. What the
          # chip cannot do for itself is a fade: its envelope steps by its own rates, not by the 64ths of a
          # second a game's sound effect fades by, so the program lowers the loudness a step at a time as the
          # frames go by (rt_sound_frames). It is called as each wait ends with the frames the pass took, and
          # on every frame once the game has stopped, so a beep struck before a halt still dies away.
          #
          # ### The sound log
          #
          # The program's own account of the sounds it made, in numbers: each sound the game makes adds the
          # number of its entry (the lowering's list of the interpreter's log entries) to a ring of words, and
          # a reader of the running program turns each back into the interpreter's own words
          # (Lowering::Sound#sound_entries). A pass that logs more than LOG_LENGTH sounds is refused by the
          # reader, as a console's is.
          module Sound
            # How many sounds the log holds at once, a power of two.
            LOG_LENGTH = 256

            LOGGED = "rt sound logged" # how many sounds were logged in all
            LOG = "rt sound log" # the numbers of the last LOG_LENGTH, a word each

            # The voice that plays a beep: the volume it is at now, 0 to 15; how many 64ths of a second each
            # step of its fade takes (0 for no fade); the count toward the next step; the byte that lets its
            # key go, which holds its pitch's top bits; and how many of the frames of the pass the beep was
            # struck in had gone by before it was struck, which do not count toward its fade.
            FADE_VOLUME = "rt sound fade volume"
            FADE_STEP = "rt sound fade step"
            FADE_COUNT = "rt sound fade count"
            FADE_OFF = "rt sound fade off"
            FADE_SKIP = "rt sound fade skip"
            # The carrier's level register for each volume, a word each (OPL2.level_for).
            LEVELS = "rt sound levels"

            WORDS = [LOGGED, FADE_VOLUME, FADE_STEP, FADE_COUNT, FADE_OFF, FADE_SKIP].freeze
            VOLUMES = 16

            # What a reader of the running program asks for.
            PLACES = [LOGGED, LOG].freeze

            def self.reserve(memory)
              WORDS.each { |name| memory.reserve(name, 4) }
              memory.reserve(LOG, LOG_LENGTH * 2)
              memory.reserve(LEVELS, VOLUMES * 4)
            end

            # The levels table, set as the program starts: [place, number] for each, under the +main_volume+ the game named.
            def self.starts(memory, main_volume: nil)
              Array.new(VOLUMES) { |volume| [memory[LEVELS] + (volume * 4), VBlank::Audio::OPL2.level_for(volume, main_volume: main_volume)] }
            end

            # A step of a fade counts 64ths of a second, so each frame adds this many frames' worth of the
            # card's clock cycles to the count (see #emit_frames).
            SIXTY_FOURTHS = 64

            # The most frames a beep's fade lasts: fifteen steps of five 64ths of a second at 70 frames a second.
            FRAMES_A_FADE_TAKES = 90

            def self.emit(asm, memory)
              at = ->(name) { X86.mem(nil, memory[name], size: 32) }
              from_interrupts = memory.reserved?(ChipLogs::VOICE_TABLE) || memory.reserved?(Music::NEXT_WAKE)
              emit_opl_write(asm, guarded: from_interrupts)
              emit_log(asm, memory, at, guarded: memory.reserved?(Music::NEXT_WAKE))
              emit_fade_start(asm, at)
              emit_frames(asm, memory, at)
            end

            # Reads of the status port after each write: about 6 for the 3.3 microseconds and 35 for the 23.
            ADDRESS_DELAY_READS = 6
            DATA_DELAY_READS = 35

            # rt_opl_write: AL = the register, BL = the value. Changes nothing else. A program that
            # plays AdLib logs has the timer's interrupt write to the card too (Runtime::ChipLogs),
            # so each write here goes with interrupts off, so that the interrupt does not come
            # between a register's number and its value. The same holds in a game whose songs play
            # from the timer's interrupt (Music, "Wakes from the timer's interrupt").
            def self.emit_opl_write(asm, guarded: false)
              asm.label("rt_opl_write")
              if guarded
                asm.pushf
                asm.cli
              end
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
              asm.mov(:dx, Console::DOSHardware::ADLIB_DATA)
              asm.mov(:al, :bl)
              asm.out_to_dx(:al)
              asm.mov(:dx, Console::DOSHardware::ADLIB_REGISTER)
              asm.mov(:cx, DATA_DELAY_READS)
              asm.label("rt_opl_data_delay")
              asm.in_from_dx(:al)
              asm.dec(:cx)
              asm.jne("rt_opl_data_delay")
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:eax)
              asm.popf if guarded
              asm.ret
            end

            # rt_sound_log: AX = the number of the sound's entry, added to the log. Changes nothing else.
            def self.emit_log(asm, memory, at, guarded: false)
              asm.label("rt_sound_log")
              if guarded # a wake from the timer's interrupt logs too, so no entry is half made when it comes
                asm.pushf
                asm.cli
              end
              asm.push(:ebx)
              asm.mov(:ebx, at.call(LOGGED))
              asm.and(:ebx, LOG_LENGTH - 1)
              asm.shl(:ebx, 1)
              asm.mov(X86.mem(:bx, memory[LOG], size: 16), :ax)
              asm.inc(at.call(LOGGED))
              asm.pop(:ebx)
              asm.popf if guarded
              asm.ret
            end

            # rt_sound_fade_start: EAX = the volume the voice starts at, ECX = how many 64ths of a second
            # each step of its fade takes (nought for none), EDX = the byte that lets its key go. The fade
            # counts from nought, and from the frame the beep is struck in: the frames of this pass that had
            # gone by (the timer's ticks since the last wait ended, rounded to frames) are not its own.
            # Changes EAX.
            def self.emit_fade_start(asm, at)
              asm.label("rt_sound_fade_start")
              asm.mov(at.call(FADE_VOLUME), :eax)
              asm.mov(at.call(FADE_STEP), :ecx)
              asm.mov(at.call(FADE_OFF), :edx)
              asm.mov(at.call(FADE_COUNT), 0)
              asm.mov(:eax, at.call(Frame::TIMER_TICKS))
              asm.sub(:eax, at.call(Frame::TICKS_MARK))
              asm.add(:eax, TICKS_A_FRAME / 2)
              asm.shr(:eax, TICKS_A_FRAME.bit_length - 1)
              # The first pass is counted as one frame however long setting up took
              # (Runtime.emit_pass_frame_count), so none of its frames are gone by when a beep is
              # struck in it.
              asm.cmp(at.call(Frame::PASSES), 0)
              asm.jne("rt_sound_fade_skip_set")
              asm.xor(:eax, :eax)
              asm.label("rt_sound_fade_skip_set")
              asm.mov(at.call(FADE_SKIP), :eax)
              asm.ret
            end

            # rt_sound_frames: ECX = the frames to move every fade on by. Changes nothing.
            #
            # A step takes FADE_STEP 64ths of a second, and a second is as many cycles of the card's clock
            # as it counts (Screen#cycles_a_second), a frame as many as it holds. So each frame adds 64
            # frames' worth of cycles to a count, and the loudness falls by one for each time the count holds
            # FADE_STEP seconds' worth of cycles: whole numbers all the way, however the frame's length and
            # the second's divide, and every step a frame owes is taken, as at 60 frames a second where a
            # fast fade owes a little over one. When the loudness reaches nothing the voice's key is let go.
            def self.emit_frames(asm, memory, at)
              asm.label("rt_sound_frames")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.mov(:eax, at.call(FADE_SKIP))
              asm.mov(at.call(FADE_SKIP), 0)
              asm.cmp(:ecx, :eax)
              asm.jbe("rt_sound_frames_none")
              asm.sub(:ecx, :eax)
              asm.jmp("rt_sound_frame_next")
              asm.label("rt_sound_frames_none")
              asm.xor(:ecx, :ecx)
              asm.label("rt_sound_frame_next")
              asm.test(:ecx, :ecx)
              asm.je("rt_sound_frames_done")
              asm.dec(:ecx)
              asm.cmp(at.call(FADE_STEP), 0)
              asm.je("rt_sound_frame_next")
              asm.cmp(at.call(FADE_VOLUME), 0)
              asm.je("rt_sound_frame_next")
              asm.add(at.call(FADE_COUNT), SIXTY_FOURTHS * memory.screen.cycles_a_frame)
              asm.label("rt_sound_step")
              asm.mov(:edx, at.call(FADE_STEP))
              asm.mov(:ebx, memory.screen.cycles_a_second)
              asm.imul(:edx, :ebx) # the cycles one step takes
              asm.mov(:eax, at.call(FADE_COUNT))
              asm.cmp(:eax, :edx)
              asm.jb("rt_sound_frame_next")
              asm.sub(:eax, :edx)
              asm.mov(at.call(FADE_COUNT), :eax)
              asm.dec(at.call(FADE_VOLUME))
              asm.mov(:ebx, at.call(FADE_VOLUME))
              asm.test(:ebx, :ebx)
              asm.je("rt_sound_key_up")
              asm.shl(:ebx, 2)
              asm.mov(:bl, X86.mem(:bx, memory[LEVELS], size: 8)) # the level, a byte of its word
              asm.mov(:al, 0x40 + ChipWrites::CARRIER)
              asm.call("rt_opl_write")
              asm.jmp("rt_sound_step")
              asm.label("rt_sound_key_up")
              asm.mov(:bl, X86.mem(nil, memory[FADE_OFF], size: 8))
              asm.mov(:al, ChipWrites::KEY_REGISTER)
              asm.call("rt_opl_write")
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
