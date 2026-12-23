# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # Songs and effects kept as logs of AdLib register writes, played on the card as they are (a game's
          # `adlib_song` and `adlib_effect`, Audio::OPL2Log).
          #
          # ### What the program holds
          #
          # A log is a few bytes a write, in the sounds segment (where the recordings are, each log from a paragraph of its own, so a soundtrack can pass 64K though no log can): a header (the ticks an interrupt holds, in 65536ths,
          # and where the log's last write ends), then each write as its register, its value and the ticks to
          # wait after it. The recording the other consoles play is not in the program at all.
          #
          # ### How ticks are kept
          #
          # The position moves on once a frame, from the frames the pass took (the same count the recordings
          # and the songs move on by, so a reader sees the log and the card agree with the interpreter's).
          # The timer's interrupt comes eight times a frame, and each time it moves every voice on by
          # `ticks_per_second / interrupts_a_second` ticks, a whole number and a part: the part is carried from
          # interrupt to interrupt in 65536ths (TICK_ACC), so the log keeps its rate exactly over any length of
          # play, at any whole rate. The writes that fall due go to the card from the interrupt, one after another
          # in the log's order, so a write reaches the card within an interrupt of its tick.
          #
          # ### Where the log ends
          #
          # The voice counts its position in samples of the recording the other consoles play, exactly as the
          # interpreter's mix counts it (a position and the part of a sample, in 65536ths, moved on by the
          # recording's step for each sample of a frame), so it ends or reads back on the frame the
          # interpreter's does, and logs `[:sample, name]` each time it reads back. A song that ends or
          # is stopped lets go of every voice of the chip.
          #
          # ### An effect beside a song
          #
          # An effect takes channel 0 of the chip. While one sounds, the song's writes to channel 0's registers
          # are kept (SHADOW) and not sent. When the effect ends, channel 0 is keyed off and then given the
          # song's settings, pitch and key as the song last wrote them. A second effect started while one sounds takes the
          # channel from it (OWNER), and the first one's writes stop reaching the card.
          module ChipLogs
            # How many logs play at once.
            VOICES = 4
            VOICE_BYTES = 48 # a field of PARA ends the 42 bytes in use; the rest is room

            # A voice's fields: whether it plays, its log's entry in the sound log, its position in samples
            # (a double word) and the part of a sample, the step of a frame (a part and a double word of whole
            # samples), the recording's length and how far it reads back (double words, 0 for a log that plays
            # once), the next write's place and the ticks to wait before it, the part of a tick carried, where
            # the writes end, the ticks a frame holds in 65536ths (a double word), where the writes start,
            # and which kind of log it is.
            ON = 0
            NAME = 2
            LPOS = 4
            LFRAC = 8
            STEP_FRAC = 10
            STEP_WHOLE = 12
            LENGTH = 16
            BACK = 20
            CURSOR = 24
            WAIT = 26
            TICK_ACC = 28
            ENDS = 30
            TICKS = 32
            START = 36
            KIND = 38
            PARA = 40

            SONG = 0
            EFFECT = 1

            # The bytes before a log's first write: the ticks a frame holds in 65536ths (a double word), and
            # where the writes end (a word, counted in the art segment), and a word kept for later.
            HEADER_BYTES = 8

            # A write: the register, the value and the ticks to wait after it (a word).
            WRITE_BYTES = 4

            VOICE_TABLE = "rt chip log voices"
            OWNER = "rt chip log owner" # the voice an effect takes channel 0 for, or nought
            SONG_WROTE = "rt chip log song wrote" # 1 once a song has written a register of channel 0
            SHADOW = "rt chip log shadow" # what the song last wrote to each register of channel 0, by register

            CHANNEL_REGISTERS = [0x20, 0x23, 0x40, 0x43, 0x60, 0x63, 0x80, 0x83, 0xe0, 0xe3, 0xc0, 0xa0, 0xb0].freeze
            KEY_REGISTERS = (0xb0..0xb8).freeze

            # What the build tells the runtime: where, in the art segment, the 256 bytes are that say, for each register,
            # whether it is one of channel 0's.
            Settings = Data.define(:channel_zero_at)

            # Whether +register+ is one of the registers of the chip's channel 0 (its two operators' and its own).
            def self.channel_zero?(register)
              [0xa0, 0xb0, 0xc0].include?(register) ||
                ([0x20, 0x40, 0x60, 0x80, 0xe0].include?(register & 0xe0) && [0, 3].include?(register & 0x1f))
            end

            # The 256 bytes of the table of channel 0's registers.
            def self.channel_zero_table = Array.new(256) { |register| channel_zero?(register) ? 1 : 0 }.pack("C*")

            def self.reserve(memory)
              memory.reserve(VOICE_TABLE, VOICES * VOICE_BYTES)
              [OWNER, SONG_WROTE].each { |name| memory.reserve(name, 4) }
              memory.reserve(SHADOW, 256)
            end

            def self.voice(field, size: 16) = X86.mem(:bx, field, size: size)

            def self.emit(asm, memory, settings)
              emit_play(asm, memory)
              emit_write(asm, memory, settings)
              emit_release(asm, memory)
              emit_stop(asm, memory)
              emit_due(asm)
              emit_step(asm, memory)
              emit_ticks(asm)
              emit_timer(asm, memory)
              emit_catch_up(asm, memory) if asm.flat?
              emit_frames(asm, memory)
            end

            # rt_chiplog_play: EAX = the number of the log entry [:sample, name], ECX = the step of a frame (the recording's
            # step of a sample times the samples of a frame), EDX = the recording's length in samples, EBX = how far it reads
            # back (0 for none), SI = where the log is in the sounds, in paragraphs, DI = its kind. It takes the first place that
            # plays nothing, or none, as the interpreter's mix loses a play with every voice sounding.
            def self.emit_play(asm, memory)
              ending = memory[VOICE_TABLE] + (VOICES * VOICE_BYTES)
              asm.label("rt_chiplog_play")
              asm.pushf
              asm.cli
              asm.push(:ebx)
              asm.push(:ebp)
              asm.push(:es)
              asm.mov(:ebp, :ebx)
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_chiplog_play_find")
              asm.cmp(voice(ON), 0)
              asm.je("rt_chiplog_play_found")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, ending)
              asm.jb("rt_chiplog_play_find")
              asm.jmp("rt_chiplog_play_done")
              asm.label("rt_chiplog_play_found")
              asm.mov(voice(NAME), :ax)
              asm.mov(voice(STEP_FRAC), :cx)
              asm.shr(:ecx, 16)
              asm.mov(voice(STEP_WHOLE, size: 32), :ecx)
              asm.mov(voice(LENGTH, size: 32), :edx)
              asm.mov(voice(BACK, size: 32), :ebp)
              asm.mov(voice(LPOS, size: 32), 0)
              asm.mov(voice(LFRAC), 0)
              asm.mov(voice(WAIT), 0)
              asm.mov(voice(TICK_ACC), 0)
              asm.mov(voice(KIND), :di)
              asm.mov(voice(PARA), :si)
              if asm.flat?
                asm.mov_segment(:ax, :sounds)
                asm.mov(:es, :ax)
                asm.movzx(:edx, :si)
                asm.shl(:edx, 4)
                asm.mov(:eax, X86.mem(:edx, 0, seg: :es, size: 32))
                asm.mov(voice(TICKS, size: 32), :eax)
                asm.mov(:ax, X86.mem(:edx, 4, seg: :es, size: 16))
              else
                asm.mov_segment(:ax, :sounds)
                asm.add(:ax, :si)
                asm.mov(:es, :ax)
                asm.mov(:eax, X86.mem(nil, 0, seg: :es, size: 32))
                asm.mov(voice(TICKS, size: 32), :eax)
                asm.mov(:ax, X86.mem(nil, 4, seg: :es, size: 16))
              end
              asm.mov(voice(ENDS), :ax)
              asm.mov(voice(START), HEADER_BYTES)
              asm.mov(voice(CURSOR), HEADER_BYTES)
              asm.mov(voice(ON), 1)
              asm.cmp(:di, EFFECT)
              asm.jne("rt_chiplog_play_done")
              asm.mov(X86.mem(nil, memory[OWNER], size: 16), :bx)
              asm.label("rt_chiplog_play_done")
              asm.pop(:es)
              asm.pop(:ebp)
              asm.pop(:ebx)
              asm.popf
              asm.ret
            end

            # rt_chiplog_write: AL = a register, DL = its value, BX = the voice writing. A song's write to channel 0 is kept, and
            # sent unless an effect has the channel; an effect's is sent only while it has the channel. Changes nothing.
            def self.emit_write(asm, memory, settings)
              asm.label("rt_chiplog_write")
              %i[eax edx esi ebx es].each { |register| asm.push(register) }
              asm.movzx(:esi, :al)
              asm.mov_segment(:ax, :art)
              asm.mov(:es, :ax)
              asm.cmp(voice(KIND), SONG)
              asm.jne("rt_chiplog_write_effect")
              asm.cmp(X86.mem(:si, settings.channel_zero_at, seg: :es, size: 8), 0)
              asm.je("rt_chiplog_write_send")
              asm.mov(X86.mem(:si, memory[SHADOW], size: 8), :dl)
              asm.mov(X86.mem(nil, memory[SONG_WROTE], size: 16), 1)
              asm.cmp(X86.mem(nil, memory[OWNER], size: 16), 0)
              asm.jne("rt_chiplog_write_left")
              asm.jmp("rt_chiplog_write_send")
              asm.label("rt_chiplog_write_effect")
              asm.cmp(X86.mem(nil, memory[OWNER], size: 16), :bx)
              asm.jne("rt_chiplog_write_left")
              asm.label("rt_chiplog_write_send")
              asm.mov(:eax, :esi)
              asm.mov(:bl, :dl)
              asm.call("rt_opl_write")
              asm.label("rt_chiplog_write_left")
              %i[es ebx esi edx eax].each { |register| asm.pop(register) }
              asm.ret
            end

            # rt_chiplog_release: BX = a voice that has ended or been stopped. A song lets go of every voice of the chip; an effect
            # that has the channel lets go of channel 0 and gives it back to the song. Changes nothing.
            def self.emit_release(asm, memory)
              asm.label("rt_chiplog_release")
              %i[eax ecx edx ebx].each { |register| asm.push(register) }
              asm.cmp(voice(KIND), SONG)
              asm.jne("rt_chiplog_release_effect")
              asm.mov(:al, KEY_REGISTERS.first)
              asm.mov(:dl, 0)
              asm.label("rt_chiplog_release_key")
              asm.call("rt_chiplog_write")
              asm.inc(:al)
              asm.cmp(:al, KEY_REGISTERS.last + 1)
              asm.jb("rt_chiplog_release_key")
              asm.jmp("rt_chiplog_released")
              asm.label("rt_chiplog_release_effect")
              asm.cmp(X86.mem(nil, memory[OWNER], size: 16), :bx)
              asm.jne("rt_chiplog_released")
              asm.mov(X86.mem(nil, memory[OWNER], size: 16), 0)
              asm.mov(:al, 0xb0)
              asm.mov(:bl, 0)
              asm.call("rt_opl_write")
              asm.cmp(X86.mem(nil, memory[SONG_WROTE], size: 16), 0)
              asm.je("rt_chiplog_released")
              CHANNEL_REGISTERS.each do |register|
                asm.mov(:al, register)
                asm.mov(:bl, X86.mem(nil, memory[SHADOW] + register, size: 8))
                asm.call("rt_opl_write")
              end
              asm.label("rt_chiplog_released")
              %i[ebx edx ecx eax].each { |register| asm.pop(register) }
              asm.ret
            end

            # rt_chiplog_stop: EAX = the number of the log entry [:sample, name] to stop, or -1 for every log. Changes nothing.
            def self.emit_stop(asm, memory)
              ending = memory[VOICE_TABLE] + (VOICES * VOICE_BYTES)
              asm.label("rt_chiplog_stop")
              asm.pushf
              asm.cli
              asm.push(:ebx)
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_chiplog_stop_each")
              asm.cmp(voice(ON), 0)
              asm.je("rt_chiplog_stop_next")
              asm.cmp(:ax, -1)
              asm.je("rt_chiplog_stop_match")
              asm.cmp(:ax, voice(NAME))
              asm.jne("rt_chiplog_stop_next")
              asm.label("rt_chiplog_stop_match")
              asm.mov(voice(ON), 0)
              asm.call("rt_chiplog_release")
              asm.label("rt_chiplog_stop_next")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, ending)
              asm.jb("rt_chiplog_stop_each")
              asm.pop(:ebx)
              asm.popf
              asm.ret
            end

            # ES = the log of the voice BX: its segment in a real-mode program, and in a flat one the selector of the sounds, with
            # the log's place in them added where it is read (rt_chiplog_due).
            def self.emit_log_into_es(asm)
              asm.mov_segment(:ax, :sounds)
              asm.add(:ax, voice(PARA)) unless asm.flat?
              asm.mov(:es, :ax)
            end

            # rt_chiplog_due: BX = a voice, ES = its log's segment. Sends the writes whose ticks have come, the first and then each
            # that follows a wait of none. Changes EAX, EDX, ESI and EDI.
            def self.emit_due(asm)
              asm.label("rt_chiplog_due")
              asm.cmp(voice(WAIT), 0)
              asm.jne("rt_chiplog_due_done")
              asm.mov(:di, voice(CURSOR))
              asm.cmp(:di, voice(ENDS))
              asm.jae("rt_chiplog_due_done")
              if asm.flat?
                # ES holds the selector of the sounds, so the log's place in them (its paragraph, times 16) is added to the cursor.
                asm.movzx(:esi, voice(PARA))
                asm.shl(:esi, 4)
                asm.movzx(:edx, :di)
                asm.add(:esi, :edx)
                asm.mov(:al, X86.mem(:esi, 0, seg: :es, size: 8))
                asm.mov(:dl, X86.mem(:esi, 1, seg: :es, size: 8))
                asm.movzx(:esi, X86.mem(:esi, 2, seg: :es, size: 16))
              else
                asm.mov(:al, X86.mem(:di, 0, seg: :es, size: 8))
                asm.mov(:dl, X86.mem(:di, 1, seg: :es, size: 8))
                asm.mov(:si, X86.mem(:di, 2, seg: :es, size: 16))
              end
              asm.mov(voice(WAIT), :si)
              asm.add(:di, WRITE_BYTES)
              asm.mov(voice(CURSOR), :di)
              asm.call("rt_chiplog_write")
              asm.jmp("rt_chiplog_due")
              asm.label("rt_chiplog_due_done")
              asm.ret
            end

            # rt_chiplog_step: BX = a voice that plays, ES = its log's segment: one frame. Moves the position on by the step of the
            # frame as the interpreter's mix does, ends or reads back where it passes the length, and then lets the frame's
            # ticks go by, sending the writes that fall due. Changes EAX, ECX, EDX, ESI and EDI.
            def self.emit_step(asm, memory)
              asm.label("rt_chiplog_step")
              asm.mov(:ax, voice(LFRAC))
              asm.add(:ax, voice(STEP_FRAC))
              asm.mov(voice(LFRAC), :ax)
              asm.mov(:eax, voice(LPOS, size: 32))
              asm.adc(:eax, voice(STEP_WHOLE, size: 32))
              asm.mov(voice(LPOS, size: 32), :eax)
              asm.cmp(:eax, voice(LENGTH, size: 32))
              asm.jb("rt_chiplog_step_still")
              asm.cmp(voice(BACK, size: 32), 0)
              asm.jne("rt_chiplog_wrap")
              asm.mov(voice(ON), 0)
              asm.call("rt_chiplog_release")
              asm.ret
              asm.label("rt_chiplog_wrap")
              asm.sub(:eax, voice(BACK, size: 32))
              asm.cmp(:eax, voice(LENGTH, size: 32))
              asm.jae("rt_chiplog_wrap")
              asm.mov(voice(LPOS, size: 32), :eax)
              asm.mov(:ax, voice(NAME))
              asm.call("rt_sound_log")
              asm.mov(:ax, voice(START))
              asm.mov(voice(CURSOR), :ax)
              asm.mov(voice(WAIT), 0)
              asm.label("rt_chiplog_step_still")
              asm.ret
            end

            # rt_chiplog_ticks: BX = a voice that plays, ES = its log's segment: the ticks the timer's interrupt holds go by, and the
            # writes that fall due are sent. The voice's writes and waits are the interrupt's alone, apart from where the frames
            # start a log again (with interrupts off). Changes EAX, ECX, EDX, ESI and EDI.
            def self.emit_ticks(asm)
              asm.label("rt_chiplog_ticks")
              asm.mov(:eax, voice(TICKS, size: 32))
              asm.label("rt_chiplog_ticks_total") # where rt_chiplog_catch_up enters, with EAX the ticks of several interrupts
              asm.movzx(:edx, voice(TICK_ACC))
              asm.add(:eax, :edx)
              asm.mov(:ecx, :eax)
              asm.shr(:ecx, 16)
              asm.and(:eax, 0xffff)
              asm.mov(voice(TICK_ACC), :ax)
              asm.call("rt_chiplog_due")
              asm.label("rt_chiplog_tick")
              asm.test(:ecx, :ecx)
              asm.je("rt_chiplog_ticks_done")
              asm.dec(:ecx)
              asm.cmp(voice(WAIT), 0)
              asm.je("rt_chiplog_tick_due")
              asm.dec(voice(WAIT))
              asm.label("rt_chiplog_tick_due")
              asm.call("rt_chiplog_due")
              asm.jmp("rt_chiplog_tick")
              asm.label("rt_chiplog_ticks_done")
              asm.ret
            end

            # rt_chiplog_timer: called by the timer's interrupt (Runtime#emit_timer), which comes 8 times a frame: each voice that
            # plays is moved on the ticks an interrupt holds. Changes nothing.
            def self.emit_timer(asm, memory)
              ending = memory[VOICE_TABLE] + (VOICES * VOICE_BYTES)
              asm.label("rt_chiplog_timer")
              %i[eax ebx ecx edx esi edi es].each { |register| asm.push(register) }
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_chiplog_timer_voice")
              asm.cmp(voice(ON), 0)
              asm.je("rt_chiplog_timer_skip")
              emit_log_into_es(asm)
              asm.call("rt_chiplog_ticks")
              asm.label("rt_chiplog_timer_skip")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, ending)
              asm.jb("rt_chiplog_timer_voice")
              %i[es edi esi edx ecx ebx eax].each { |register| asm.pop(register) }
              asm.ret
            end

            # rt_chiplog_catch_up (a flat program's): EBP = how many of the timer's interrupts went by while the processor was in
            # real mode, in a call to DOS, where the program's own routine could not run. Each voice that plays is moved on by
            # all of them in one go, as the same number of rt_chiplog_timer calls would. Changes nothing.
            def self.emit_catch_up(asm, memory)
              ending = memory[VOICE_TABLE] + (VOICES * VOICE_BYTES)
              asm.label("rt_chiplog_catch_up")
              %i[eax ebx ecx edx esi edi es].each { |register| asm.push(register) }
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_chiplog_catch_up_voice")
              asm.cmp(voice(ON), 0)
              asm.je("rt_chiplog_catch_up_skip")
              emit_log_into_es(asm)
              asm.mov(:eax, voice(TICKS, size: 32))
              asm.imul(:eax, :ebp)
              asm.call("rt_chiplog_ticks_total")
              asm.label("rt_chiplog_catch_up_skip")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, ending)
              asm.jb("rt_chiplog_catch_up_voice")
              %i[es edi esi edx ecx ebx eax].each { |register| asm.pop(register) }
              asm.ret
            end

            # rt_chiplog_frames: ECX = the frames the interpreter would have mixed. Each voice that plays is moved on one frame
            # at a time. Changes nothing.
            def self.emit_frames(asm, memory)
              ending = memory[VOICE_TABLE] + (VOICES * VOICE_BYTES)
              asm.label("rt_chiplog_frames")
              %i[eax ebx ecx edx esi edi es].each { |register| asm.push(register) }
              asm.label("rt_chiplog_frame_next")
              asm.test(:ecx, :ecx)
              asm.je("rt_chiplog_frames_done")
              asm.dec(:ecx)
              asm.push(:ecx)
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_chiplog_frame_voice")
              asm.cmp(voice(ON), 0)
              asm.je("rt_chiplog_frame_skip")
              emit_log_into_es(asm)
              asm.pushf
              asm.cli
              asm.call("rt_chiplog_step")
              asm.popf
              asm.label("rt_chiplog_frame_skip")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, ending)
              asm.jb("rt_chiplog_frame_voice")
              asm.pop(:ecx)
              asm.jmp("rt_chiplog_frame_next")
              asm.label("rt_chiplog_frames_done")
              %i[es edi esi edx ecx ebx eax].each { |register| asm.pop(register) }
              asm.ret
            end
          end
        end
      end
    end
  end
end
