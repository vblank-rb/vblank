# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # The Sound Blaster, played from a mix the processor makes.
          #
          # ### The card
          #
          # A Sound Blaster plays one stream of 8-bit samples: it has no voices of its own, so the processor adds
          # the game's recordings together (the mix) and the card plays the sum. The card is a DSP at port 220h
          # that asks the processor for each sample by DMA, which is the card reading memory by itself, without
          # the processor's help (IRQ 5 and DMA channel 1, as `BLASTER=A220 I5 D1` says).
          #
          # ### Why a buffer in halves
          #
          # The DMA reads a buffer of two halves over and over (auto-init: it goes back to the start by itself),
          # and the DSP interrupts the processor each time it has played a half (the block). While the card
          # plays one half, the interrupt routine (rt_sample_irq) mixes the next into the other. A game cannot
          # fill a buffer in step with the card: a pass of the game can take any number of frames, and the
          # card's clock is its own, so a mix made once a frame would run dry or pile up. The interrupt is the
          # card saying "I am out", at the moment it is. A buffer of one block would stop between blocks, and
          # one of many would delay the sound by all of them, so two halves is the least that never stops
          # (the period's usual habit). A half is HALF samples, about 20 to 30 milliseconds.
          #
          # The buffer must not cross a 64K boundary of the machine's memory, which the DMA's address counter
          # cannot carry over, so the program works out where its data segment is and moves the buffer up to
          # the boundary where it would cross (#emit_start).
          #
          # ### The mix
          #
          # The same arithmetic Reference::Mixer does: each voice reads its recording from where it got to, a
          # sample times its loudness over 512, added to a sum for that place in the half; each sum is held to
          # -128..127 and made unsigned for the card. A voice reads at its step (IR::Mixing.step, in 65536ths of
          # a sample) and reads back by BACK at the end of its recording, or stops where BACK is nought. A
          # game's main volume scales each sum as the computers' builds scale theirs (rg_sound).
          #
          # ### Two counts of where a voice has got to
          #
          # The sound log says [:sample, name] each time a voice that loops reads back, and a voice that
          # stops frees its place for the next play. Those happen a frame at a time in the interpreter, so the
          # program counts them a frame at a time too (rt_sample_frames): LPOS and LFRAC are the position in
          # the interpreter's frames, which a pass's wait advances, and ON says whether the voice sounds.
          # The mix is played by the card's own clock, which does not keep step with the frames, so it reads
          # from APOS and AFRAC and stops by itself at the end of a recording (AON). The two start together,
          # and the sound is the mix's, the log is the frames'.
          module Samples
            # How many recordings sound together (Console::DOS.recordings_at_once).
            VOICES = Console::DOS.recordings_at_once

            # The game's own wave and noise voices sound beside the recordings' (and never count toward their number):
            # the mix reads the wave voice as a recording of one wave, and makes the noise voice's hiss itself.
            WAVE_VOICE = VOICES
            NOISE_VOICE = VOICES + 1
            VOICES_IN_ALL = VOICES + 2

            # A voice is sixteen words, each at these offsets.
            VOICE_BYTES = 32
            ON = 0 # 1 while the voice sounds, as the frames count them
            NAME = 2 # the number of the log entry [:sample, name] its play wrote
            STEP_FRAC = 4 # the step, in 65536ths of a sample: its low half
            STEP_WHOLE = 6 # ...and its high half
            LOUDNESS = 8 # out of 512
            BACK = 10 # how far it reads back at its end, or 0 for a voice that stops there
            LENGTH = 12 # the recording's samples
            PARA = 14 # where the recording is in the sounds, in paragraphs
            LPOS = 16 # the sample the frames have reached, and the part of one
            LFRAC = 18
            APOS = 20 # the sample the card's mix has reached, and the part of one
            AFRAC = 22
            AON = 24 # 1 while the mix reads it

            # What the noise voice keeps where a recording keeps its own, which it has no use for (its step is the
            # steps of the hiss for each sample the card plays).
            N_VOLUME = LOUDNESS # 0 to 15
            N_FADE_SAMPLES = BACK # how many samples each step of volume lasts, or 0 for a hit that does not fade
            N_FADE_COUNT = LENGTH # ...and how many are left of this step
            N_ROW = LPOS # the row of bits the hiss is made of
            N_MASK = LFRAC # the bits flipped where a bit falls off its end
            N_HIGH = APOS # whether the last bit that fell off was a 1
            N_PHASE = AFRAC # the part of a step of the hiss the samples so far have made
            N_AMPLITUDE = 26 # how far from 0 a sample goes, up or down

            # The samples in one half of the buffer: the interrupt comes this often.
            HALF = 256

            VOICE_TABLE = "rt samples voices"
            FILL = "rt samples fill" # which half the interrupt mixes into next, 0 or 1
            BUFFER_AT = "rt samples buffer" # where the buffer's first half is in the data segment
            SUMS = "rt samples sums" # a double word for each sample of a half
            OUT = "rt samples out" # room for the buffer, and as much more to move it up to a 64K boundary

            WORDS = [FILL, BUFFER_AT].freeze
            PLACES = [VOICE_TABLE].freeze

            # What a reader of the running program needs to say which recordings sound.
            def self.places(memory) = PLACES.to_h { |name| [name, memory[name]] }

            def self.reserve(memory)
              WORDS.each { |name| memory.reserve(name, 4) }
              memory.reserve(VOICE_TABLE, VOICES_IN_ALL * VOICE_BYTES)
              memory.reserve(SUMS, HALF * 4)
              memory.reserve(OUT, HALF * 2 * 3)
            end

            H = Console::DOSHardware

            # What the build holds for the program: +per_frame+, the samples a frame of the interpreter holds,
            # +time_constant+, the card's own number for the rate, and +main_volume+ (or nil).
            Settings = Data.define(:per_frame, :time_constant, :main_volume, :rate)

            def self.emit(asm, memory, settings)
              at = ->(name) { X86.mem(nil, memory[name], size: 32) }
              emit_write_command(asm)
              emit_start(asm, memory, settings, at)
              emit_irq(asm, memory, settings, at)
              emit_play(asm, memory)
              emit_wave_and_noise(asm, memory)
              emit_noise_commands(asm, memory, settings)
              emit_stop(asm, memory)
              emit_frames(asm, memory, settings)
            end

            # The place of +field+ in the voice +BX+ holds.
            def self.voice(field) = X86.mem(:bx, field, size: 16)

            # rt_sb_write: AL = a byte for the DSP, sent when it can take one. A card that never can leaves it sent
            # to nobody after a while, rather than a program that waits for ever. Changes AX and DX.
            def self.emit_write_command(asm)
              asm.label("rt_sb_write")
              asm.push(:cx)
              asm.mov(:ah, :al)
              asm.mov(:dx, H::SOUND_BLASTER_WRITE)
              asm.xor(:cx, :cx)
              asm.label("rt_sb_write_wait")
              asm.in_from_dx(:al)
              asm.test(:al, 0x80)
              asm.je("rt_sb_write_ready")
              asm.dec(:cx)
              asm.jne("rt_sb_write_wait")
              asm.label("rt_sb_write_ready")
              asm.mov(:al, :ah)
              asm.out_to_dx(:al)
              asm.pop(:cx)
              asm.ret
            end

            # rt_sample_start: the card reset, switched on and set to the mix's rate, the buffer filled with
            # silence and handed to the DMA, the interrupt's routine put where the processor looks for it, and
            # the DSP told to play. Called once as the program starts. A PC with no card in it answers none of
            # this, and the program then plays on in silence. Changes nothing.
            def self.emit_start(asm, memory, settings, at)
              asm.label("rt_sample_start")
              %i[eax ebx ecx edx esi edi].each { |register| asm.push(register) }
              asm.push(:es)
              # THE CARD'S RESET: a 1 and then a 0 to its reset port, a few reads apart, and it answers AAh from
              # its read port once it is ready.
              asm.mov(:dx, H::SOUND_BLASTER_RESET)
              asm.mov(:al, 1)
              asm.out_to_dx(:al)
              asm.mov(:cx, 16)
              asm.label("rt_sample_reset_delay")
              asm.in_from_dx(:al)
              asm.dec(:cx)
              asm.jne("rt_sample_reset_delay")
              asm.xor(:al, :al)
              asm.out_to_dx(:al)
              asm.mov(:dx, H::SOUND_BLASTER_STATUS)
              asm.xor(:cx, :cx)
              asm.label("rt_sample_reset_poll")
              asm.in_from_dx(:al)
              asm.test(:al, 0x80)
              asm.jne("rt_sample_reset_ready")
              asm.dec(:cx)
              asm.jne("rt_sample_reset_poll")
              asm.jmp("rt_sample_start_done")
              asm.label("rt_sample_reset_ready")
              asm.mov(:dx, H::SOUND_BLASTER_READ)
              asm.in_from_dx(:al)
              asm.cmp(:al, 0xAA)
              asm.jne("rt_sample_start_done")
              asm.mov(:al, 0xD1) # the speaker on
              asm.call("rt_sb_write")
              asm.mov(:al, 0x40) # the rate, as a time constant
              asm.call("rt_sb_write")
              asm.mov(:al, settings.time_constant)
              asm.call("rt_sb_write")
              emit_buffer_address(asm, memory)
              emit_dma(asm)
              # The interrupt's routine, and the interrupt controller let it through.
              asm.xor(:cx, :cx)
              asm.mov(:es, :cx)
              asm.cli
              asm.mov_offset(:ax, "rt_sample_irq")
              asm.mov(X86.mem(nil, H::SOUND_BLASTER_VECTOR, seg: :es), :ax)
              asm.mov(X86.mem(nil, H::SOUND_BLASTER_VECTOR + 2, seg: :es), :cs)
              asm.in_byte(H::PIC_MASK)
              asm.and(:al, 0xFF ^ (1 << H::SOUND_BLASTER_IRQ))
              asm.out_byte(H::PIC_MASK)
              asm.sti
              # PLAY: a block of HALF samples, over and over (the DSP's auto-init DMA command).
              asm.mov(:al, 0x48)
              asm.call("rt_sb_write")
              asm.mov(:al, (HALF - 1) & 0xFF)
              asm.call("rt_sb_write")
              asm.mov(:al, (HALF - 1) >> 8)
              asm.call("rt_sb_write")
              asm.mov(:al, 0x1C)
              asm.call("rt_sb_write")
              asm.label("rt_sample_start_done")
              asm.pop(:es)
              %i[edi esi edx ecx ebx eax].each { |register| asm.pop(register) }
              asm.ret
            end

            # The buffer filled with silence, 80h for each sample, and where the machine has it: AX = the
            # low 16 bits of its address and DL = the rest (the DMA's page). The buffer's two halves must not
            # cross a 64K boundary, so where they would the buffer starts at the boundary, in the room OUT keeps.
            def self.emit_buffer_address(asm, memory)
              asm.mov(:ax, :ds)
              asm.mov(:dx, :ax)
              asm.shl(:ax, 4)
              asm.shr(:dx, 12)
              asm.add(:ax, memory[OUT])
              asm.adc(:dx, 0)
              asm.mov(:cx, memory[OUT])
              asm.mov(:bx, :ax)
              asm.add(:bx, HALF * 2)
              asm.jae("rt_sample_buffer_fits")
              asm.neg(:ax) # how far the boundary is
              asm.add(:cx, :ax)
              asm.xor(:ax, :ax)
              asm.inc(:dx)
              asm.label("rt_sample_buffer_fits")
              asm.mov(X86.mem(nil, memory[BUFFER_AT], size: 16), :cx)
              asm.push(:ax)
              asm.push(:dx)
              asm.mov(:ax, :ds)
              asm.mov(:es, :ax)
              asm.mov(:di, :cx)
              asm.mov(:cx, HALF)
              asm.mov(:ax, 0x8080)
              asm.stos(16, rep: true)
              asm.pop(:dx)
              asm.pop(:ax)
            end

            # The DMA controller told to read the buffer for channel 1 over and over: channel masked, then
            # its mode (auto-init, read from memory), its address and count (one less than the bytes) and
            # its page, and unmasked. AX and DL hold the address as #emit_buffer_address leaves them.
            def self.emit_dma(asm)
              asm.mov(:bx, :ax)
              asm.mov(:al, 4 | H::SOUND_BLASTER_DMA)
              asm.out_byte(H::DMA_MASK)
              asm.xor(:al, :al)
              asm.out_byte(H::DMA_CLEAR_FLIPFLOP)
              asm.mov(:al, 0x40 | 0x10 | 0x08 | H::SOUND_BLASTER_DMA) # single, auto-init, memory to card
              asm.out_byte(H::DMA_MODE)
              asm.mov(:al, :bl)
              asm.out_byte(H::DMA_ADDRESS)
              asm.mov(:al, :bh)
              asm.out_byte(H::DMA_ADDRESS)
              asm.mov(:al, :dl)
              asm.out_byte(H::DMA_PAGE)
              asm.xor(:al, :al)
              asm.out_byte(H::DMA_CLEAR_FLIPFLOP)
              asm.mov(:al, ((HALF * 2) - 1) & 0xFF)
              asm.out_byte(H::DMA_COUNT)
              asm.mov(:al, ((HALF * 2) - 1) >> 8)
              asm.out_byte(H::DMA_COUNT)
              asm.mov(:al, H::SOUND_BLASTER_DMA)
              asm.out_byte(H::DMA_MASK)
            end

            # rt_sample_irq: the card has played a half. It is told the processor heard, the interrupt
            # controller is told the interrupt is served, and the half just played is mixed again.
            def self.emit_irq(asm, memory, settings, at)
              asm.label("rt_sample_irq")
              %i[eax ebx ecx edx esi edi ebp].each { |register| asm.push(register) }
              asm.push(:ds)
              asm.push(:es)
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
              asm.mov(:dx, H::SOUND_BLASTER_STATUS)
              asm.in_from_dx(:al)
              asm.mov(:al, H::END_OF_INTERRUPT)
              asm.out_byte(H::INTERRUPT_CONTROLLER)
              asm.sti # the timer and the keyboard are let through while the mix is made
              asm.call("rt_sample_mix")
              asm.pop(:es)
              asm.pop(:ds)
              %i[ebp edi esi edx ecx ebx eax].each { |register| asm.pop(register) }
              asm.iret
              emit_mix(asm, memory, settings, at)
            end

            # rt_sample_mix: the half after the one the card is playing, made from the voices the card's mix
            # reads, and the next one is the other half.
            def self.emit_mix(asm, memory, settings, at)
              asm.label("rt_sample_mix")
              asm.mov(:ax, :ds)
              asm.mov(:es, :ax)
              # Which half, and where it is.
              asm.mov(:di, X86.mem(nil, memory[BUFFER_AT], size: 16))
              asm.cmp(at.call(FILL), 0)
              asm.je("rt_sample_half_chosen")
              asm.add(:di, HALF)
              asm.label("rt_sample_half_chosen")
              asm.xor(at.call(FILL), 1)
              asm.push(:di)
              # Is any voice sounding? None is silence, 80h each.
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.mov(:cx, VOICES_IN_ALL)
              asm.xor(:dx, :dx)
              asm.label("rt_sample_count_voices")
              asm.cmp(voice(AON), 0)
              asm.je("rt_sample_voice_counted")
              asm.inc(:dx)
              asm.label("rt_sample_voice_counted")
              asm.add(:bx, VOICE_BYTES)
              asm.dec(:cx)
              asm.jne("rt_sample_count_voices")
              asm.test(:dx, :dx)
              asm.jne("rt_sample_mix_voices")
              asm.mov(:cx, HALF / 4)
              asm.mov(:eax, 0x8080_8080)
              asm.stos(32, rep: true)
              asm.pop(:di)
              asm.ret
              asm.label("rt_sample_mix_voices")
              asm.mov(:di, memory[SUMS])
              asm.mov(:cx, HALF)
              asm.xor(:eax, :eax)
              asm.stos(32, rep: true)
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.mov(:dx, VOICES + 1)
              asm.label("rt_sample_next_voice")
              asm.cmp(voice(AON), 0)
              asm.je("rt_sample_voice_done")
              asm.push(:dx)
              emit_mix_voice(asm, memory)
              asm.pop(:dx)
              asm.label("rt_sample_voice_done")
              asm.add(:bx, VOICE_BYTES)
              asm.dec(:dx)
              asm.jne("rt_sample_next_voice")
              emit_mix_noise(asm, memory)
              emit_make_bytes(asm, memory, settings)
              asm.ret
            end

            # One voice's half added into the sums: BX = the voice. A sample is the recording's byte times
            # the voice's loudness over 512, and the voice moves on by its step.
            def self.emit_mix_voice(asm, memory)
              asm.mov_segment(:ax, :sounds)
              asm.add(:ax, voice(PARA))
              asm.mov(:es, :ax)
              asm.movzx(:ebp, voice(LOUDNESS))
              asm.mov(:si, voice(APOS))
              asm.mov(:dx, voice(AFRAC))
              asm.mov(:di, memory[SUMS])
              asm.mov(:cx, HALF)
              asm.label("rt_sample_mix_sample")
              asm.movsx(:eax, X86.mem(:si, 0, seg: :es, size: 8))
              asm.imul(:eax, :ebp)
              asm.sar(:eax, 9)
              asm.add(X86.mem(:di, 0, size: 32), :eax)
              asm.add(:di, 4)
              asm.add(:dx, voice(STEP_FRAC))
              asm.adc(:si, voice(STEP_WHOLE))
              asm.cmp(:si, voice(LENGTH))
              asm.jb("rt_sample_mix_next")
              asm.mov(:ax, voice(BACK))
              asm.test(:ax, :ax)
              asm.je("rt_sample_mix_ended")
              asm.label("rt_sample_mix_wrap")
              asm.sub(:si, :ax)
              asm.cmp(:si, voice(LENGTH))
              asm.jae("rt_sample_mix_wrap")
              asm.label("rt_sample_mix_next")
              asm.dec(:cx)
              asm.jne("rt_sample_mix_sample")
              asm.mov(voice(APOS), :si)
              asm.mov(voice(AFRAC), :dx)
              asm.jmp("rt_sample_mix_voice_left")
              asm.label("rt_sample_mix_ended")
              asm.mov(voice(AON), 0)
              asm.label("rt_sample_mix_voice_left")
              asm.mov(:ax, :ds)
              asm.mov(:es, :ax)
            end

            # The sums as the card's bytes: scaled by the main volume where the game set one, held to what a
            # byte holds, and made unsigned. The half's place is on the stack.
            def self.emit_make_bytes(asm, memory, settings)
              asm.pop(:di)
              asm.mov(:si, memory[SUMS])
              asm.mov(:cx, HALF)
              asm.mov(:ebx, 127) if settings.main_volume
              asm.mov(:ebp, settings.main_volume) if settings.main_volume
              asm.label("rt_sample_make_byte")
              asm.mov(:eax, X86.mem(:si, 0, size: 32))
              if settings.main_volume
                asm.imul(:eax, :ebp)
                asm.cdq
                asm.idiv(:ebx)
              end
              asm.cmp(:eax, 127)
              asm.jle("rt_sample_not_over")
              asm.mov(:eax, 127)
              asm.label("rt_sample_not_over")
              asm.cmp(:eax, -128)
              asm.jge("rt_sample_not_under")
              asm.mov(:eax, -128)
              asm.label("rt_sample_not_under")
              asm.add(:al, 128)
              asm.mov(X86.mem(:di, 0, size: 8), :al)
              asm.inc(:di)
              asm.add(:si, 4)
              asm.dec(:cx)
              asm.jne("rt_sample_make_byte")
            end

            # rt_sample_play: EAX = the number of the log entry [:sample, name], ECX = the step, EDX = the loudness
            # out of 512, EBX = how far it reads back at its end (0 for none), SI = the recording's length in
            # samples, DI = where it is in the sounds, in paragraphs. It takes the first place no voice sounds in,
            # or none: with every voice sounding, the play is lost, as Reference::Mixer#start loses it.
            # Done with interrupts off, since the mix reads the voice table. Changes nothing.
            def self.emit_play(asm, memory)
              asm.label("rt_sample_play")
              asm.pushf
              asm.cli
              asm.push(:ebx)
              asm.push(:ebp)
              asm.mov(:ebp, :ebx)
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_sample_play_find")
              asm.cmp(voice(ON), 0)
              asm.je("rt_sample_play_found")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, memory[VOICE_TABLE] + (VOICES * VOICE_BYTES))
              asm.jb("rt_sample_play_find")
              asm.jmp("rt_sample_play_done")
              asm.label("rt_sample_play_found")
              asm.call("rt_sample_set_voice")
              asm.mov(voice(ON), 1)
              asm.label("rt_sample_play_done")
              asm.pop(:ebp)
              asm.pop(:ebx)
              asm.popf
              asm.ret

              # rt_sample_set_voice: the voice BX started at its recording's top: EAX = the log entry's number, ECX =
              # the step, EDX = the loudness, SI = the length, DI = the paragraph, BP = how far it reads back.
              asm.label("rt_sample_set_voice")
              asm.mov(voice(NAME), :ax)
              asm.mov(voice(STEP_FRAC), :cx)
              asm.shr(:ecx, 16)
              asm.mov(voice(STEP_WHOLE), :cx)
              asm.mov(voice(LOUDNESS), :dx)
              asm.mov(voice(LENGTH), :si)
              asm.mov(voice(PARA), :di)
              asm.mov(voice(BACK), :bp)
              [LPOS, LFRAC, APOS, AFRAC].each { |field| asm.mov(voice(field), 0) }
              asm.mov(voice(AON), 1)
              asm.ret
            end

            # rt_wave_play: the wave voice started on a waveform, which the mix reads as a recording that loops (the
            # arguments of rt_sample_play, but for the log entry's number, which it has no use for). The voice is
            # never counted by the frames: it sounds until stopped, and logs nothing as it goes round.
            # rt_wave_stop: the wave voice stopped. rt_noise_play: the noise voice started on a hit: EAX = its step, in
            # 65536ths of a step of the hiss for each sample, ECX = the row of bits to start from, EBX = the bits
            # flipped, EDX = its volume, SI = how many samples each step of volume lasts (0 for none).
            def self.emit_wave_and_noise(asm, memory)
              wave_at = memory[VOICE_TABLE] + (WAVE_VOICE * VOICE_BYTES)
              noise_at = memory[VOICE_TABLE] + (NOISE_VOICE * VOICE_BYTES)
              asm.label("rt_wave_play")
              asm.pushf
              asm.cli
              asm.push(:ebx)
              asm.push(:ebp)
              asm.mov(:ebp, :ebx)
              asm.mov(:bx, wave_at)
              asm.call("rt_sample_set_voice")
              asm.pop(:ebp)
              asm.pop(:ebx)
              asm.popf
              asm.ret

              asm.label("rt_wave_stop")
              asm.mov(X86.mem(nil, wave_at + AON, size: 16), 0)
              asm.ret

              asm.label("rt_noise_play")
              asm.pushf
              asm.cli
              asm.push(:edi)
              asm.mov(:di, noise_at)
              asm.mov(X86.mem(:di, STEP_FRAC, size: 16), :ax)
              asm.shr(:eax, 16)
              asm.mov(X86.mem(:di, STEP_WHOLE, size: 16), :ax)
              asm.mov(X86.mem(:di, N_ROW, size: 16), :cx)
              asm.mov(X86.mem(:di, N_MASK, size: 16), :bx)
              asm.mov(X86.mem(:di, N_VOLUME, size: 16), :dx)
              asm.mov(:ax, :dx)
              asm.shl(:ax, 3)
              asm.sub(:ax, :dx) # seven for each step of volume
              asm.mov(X86.mem(:di, N_AMPLITUDE, size: 16), :ax)
              asm.mov(X86.mem(:di, N_FADE_SAMPLES, size: 16), :si)
              asm.mov(X86.mem(:di, N_FADE_COUNT, size: 16), :si)
              asm.mov(X86.mem(:di, N_PHASE, size: 16), 0)
              asm.mov(X86.mem(:di, N_HIGH, size: 16), 0)
              asm.mov(X86.mem(:di, AON, size: 16), 1)
              asm.test(:dx, :dx)
              asm.jne("rt_noise_play_done")
              asm.mov(X86.mem(:di, AON, size: 16), 0)
              asm.label("rt_noise_play_done")
              asm.pop(:edi)
              asm.popf
              asm.ret
            end

            # What a song's noise part tells the hiss (ChipWrites::NoiseCommand, run by Runtime::Music's groups). Every
            # register but EAX and EBX, which the group loads each command into, comes back as it was.
            #
            # rt_noise_strike: AX = how many ticks one step of the hiss lasts (Audio::Sound.noise_note_step_ticks), BX = the
            # hit: its bit 0 is a metallic rattle, bits 1 to 3 how many 64ths of a second each step of volume lasts, bit 4
            # keeps the volume the music volume has just set, and bits 8 to 11 are the volume. The steps the hiss takes for
            # each sample are the clock over the ticks, worked out here as a division of the clock (in 65536ths of a step
            # for each sample) by the ticks.
            # rt_noise_level: AX = a volume of 0 to 15, which the voice is at from here and no longer fades from (a note that
            # swells climbs by this command, so a fade must not pull it back down; a hit's own level is set before it is
            # struck, and the strike gives it its fade). The voice sounds or not as it did.
            # rt_noise_stop: the hiss lets go.
            def self.emit_noise_commands(asm, memory, settings)
              noise_at = memory[VOICE_TABLE] + (NOISE_VOICE * VOICE_BYTES)
              field = ->(name) { X86.mem(nil, noise_at + name, size: 16) }
              scale = (VBlank::Audio::Sound::NOISE_CLOCK_HZ * 65_536) / settings.rate
              asm.label("rt_noise_strike")
              asm.push(:edx)
              asm.push(:ecx)
              asm.push(:esi)
              asm.push(:ebp)
              asm.movzx(:esi, :bx)
              asm.movzx(:ecx, :ax)
              asm.mov(:eax, scale)
              asm.xor(:edx, :edx)
              asm.div(:ecx)
              asm.mov(:edx, :esi)
              asm.shr(:edx, 8)
              asm.test(:si, 16)
              asm.je("rt_noise_strike_volume")
              asm.movzx(:edx, field.call(N_VOLUME))
              asm.label("rt_noise_strike_volume")
              asm.mov(:ebp, :esi)
              asm.shr(:ebp, 1)
              asm.and(:ebp, 7)
              asm.mov(:ecx, settings.rate / 64)
              asm.imul(:ebp, :ecx)
              asm.mov(:ecx, 32_767)
              asm.mov(:ebx, 3 << 13)
              asm.test(:si, 1)
              asm.je("rt_noise_strike_row")
              asm.mov(:ecx, 127)
              asm.mov(:ebx, 3 << 5)
              asm.label("rt_noise_strike_row")
              asm.mov(:esi, :ebp)
              asm.call("rt_noise_play")
              asm.pop(:ebp)
              asm.pop(:esi)
              asm.pop(:ecx)
              asm.pop(:edx)
              asm.ret

              asm.label("rt_noise_level")
              asm.mov(field.call(N_VOLUME), :ax)
              asm.push(:dx)
              asm.mov(:dx, :ax)
              asm.shl(:ax, 3)
              asm.sub(:ax, :dx) # seven for each step of volume
              asm.mov(field.call(N_AMPLITUDE), :ax)
              asm.pop(:dx)
              asm.mov(field.call(N_FADE_SAMPLES), 0)
              asm.ret

              asm.label("rt_noise_stop")
              asm.mov(field.call(AON), 0)
              asm.ret
            end

            # The noise voice's half added into the sums, as the hiss the console's own noise voice makes: a row of
            # bits that steps at the voice's rate and whose last bit to fall off is the sample's sign, held until
            # the next sample (Backends::Native's noise_sample). A voice that fades loses a step of volume each time
            # its count of samples runs out, and stops at nothing.
            def self.emit_mix_noise(asm, memory)
              noise = ->(field, size = 16) { X86.mem(:bx, field, size: size) }
              asm.mov(:bx, memory[VOICE_TABLE] + (NOISE_VOICE * VOICE_BYTES))
              asm.cmp(noise.call(AON), 0)
              asm.je("rt_noise_left")
              asm.mov(:si, noise.call(N_ROW))
              asm.mov(:dx, noise.call(N_PHASE))
              asm.mov(:di, memory[SUMS])
              asm.mov(:cx, HALF)
              asm.label("rt_noise_sample")
              asm.add(:dx, noise.call(STEP_FRAC))
              asm.mov(:bp, noise.call(STEP_WHOLE))
              asm.adc(:bp, 0)
              asm.je("rt_noise_stepped")
              asm.label("rt_noise_step")
              asm.shr(:si, 1)
              asm.setb(:al)
              asm.jae("rt_noise_not_fallen")
              asm.xor(:si, noise.call(N_MASK))
              asm.label("rt_noise_not_fallen")
              asm.dec(:bp)
              asm.jne("rt_noise_step")
              asm.mov(noise.call(N_HIGH, 8), :al)
              asm.label("rt_noise_stepped")
              asm.movzx(:eax, noise.call(N_AMPLITUDE))
              asm.cmp(noise.call(N_HIGH), 0)
              asm.jne("rt_noise_high")
              asm.neg(:eax)
              asm.label("rt_noise_high")
              asm.add(X86.mem(:di, 0, size: 32), :eax)
              asm.add(:di, 4)
              asm.cmp(noise.call(N_FADE_SAMPLES), 0)
              asm.je("rt_noise_next")
              asm.dec(noise.call(N_FADE_COUNT))
              asm.jne("rt_noise_next")
              asm.mov(:ax, noise.call(N_FADE_SAMPLES))
              asm.mov(noise.call(N_FADE_COUNT), :ax)
              asm.dec(noise.call(N_VOLUME))
              asm.mov(:ax, noise.call(N_VOLUME))
              asm.shl(:ax, 3)
              asm.sub(:ax, noise.call(N_VOLUME))
              asm.mov(noise.call(N_AMPLITUDE), :ax)
              asm.cmp(noise.call(N_VOLUME), 0)
              asm.jne("rt_noise_next")
              asm.mov(noise.call(AON), 0)
              asm.jmp("rt_noise_left")
              asm.label("rt_noise_next")
              asm.dec(:cx)
              asm.jne("rt_noise_sample")
              asm.mov(noise.call(N_ROW), :si)
              asm.mov(noise.call(N_PHASE), :dx)
              asm.label("rt_noise_left")
            end

            # rt_sample_stop: EAX = the number of the log entry [:sample, name] of the voices to stop, or -1 for
            # every voice. Changes nothing.
            def self.emit_stop(asm, memory)
              asm.label("rt_sample_stop")
              asm.pushf
              asm.cli
              asm.push(:ebx)
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_sample_stop_each")
              asm.cmp(:ax, -1)
              asm.je("rt_sample_stop_this")
              asm.cmp(:ax, voice(NAME))
              asm.jne("rt_sample_stop_next")
              asm.label("rt_sample_stop_this")
              asm.mov(voice(ON), 0)
              asm.mov(voice(AON), 0)
              asm.label("rt_sample_stop_next")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, memory[VOICE_TABLE] + (VOICES * VOICE_BYTES))
              asm.jb("rt_sample_stop_each")
              asm.pop(:ebx)
              asm.popf
              asm.ret
            end

            # rt_sample_frames: ECX = the frames the interpreter would have mixed, which move each voice on as its
            # frames count (LPOS and LFRAC). A voice that plays once is over when its position is past its
            # recording. A voice that reads back does so wherever the position passes the end, and each time it
            # does the sound log says so: the position is walked a sample at a time to find where, as the
            # interpreter's mix does (Reference::Mixer#mix_voice). Changes nothing.
            def self.emit_frames(asm, memory, settings)
              ending = memory[VOICE_TABLE] + (VOICES * VOICE_BYTES)
              asm.label("rt_sample_frames")
              %i[eax ebx ecx edx esi].each { |register| asm.push(register) }
              asm.label("rt_sample_frame_next")
              asm.test(:ecx, :ecx)
              asm.je("rt_sample_frames_done")
              asm.dec(:ecx)
              asm.push(:ecx)
              asm.mov(:bx, memory[VOICE_TABLE])
              asm.label("rt_sample_frame_voice")
              asm.cmp(voice(ON), 0)
              asm.je("rt_sample_frame_skip")
              asm.cmp(voice(BACK), 0)
              asm.jne("rt_sample_frame_loop")
              # A voice that plays once: its position and the part of a sample in one number of 32 bits, moved on by
              # the step of every sample of the frame at once.
              asm.movzx(:eax, voice(LPOS))
              asm.shl(:eax, 16)
              asm.mov(:ax, voice(LFRAC))
              asm.movzx(:edx, voice(STEP_WHOLE))
              asm.shl(:edx, 16)
              asm.mov(:dx, voice(STEP_FRAC))
              asm.mov(:ecx, settings.per_frame)
              asm.imul(:edx, :ecx)
              asm.add(:eax, :edx)
              asm.jb("rt_sample_frame_over")
              asm.mov(voice(LFRAC), :ax)
              asm.shr(:eax, 16)
              asm.cmp(:ax, voice(LENGTH))
              asm.jae("rt_sample_frame_over")
              asm.mov(voice(LPOS), :ax)
              asm.jmp("rt_sample_frame_skip")
              asm.label("rt_sample_frame_over")
              asm.mov(voice(ON), 0)
              asm.jmp("rt_sample_frame_skip")
              asm.label("rt_sample_frame_loop")
              asm.mov(:si, voice(LPOS))
              asm.mov(:dx, voice(LFRAC))
              asm.mov(:cx, settings.per_frame)
              asm.label("rt_sample_frame_sample")
              asm.add(:dx, voice(STEP_FRAC))
              asm.adc(:si, voice(STEP_WHOLE))
              asm.cmp(:si, voice(LENGTH))
              asm.jb("rt_sample_frame_sample_next")
              asm.mov(:ax, voice(BACK))
              asm.label("rt_sample_frame_wrap")
              asm.sub(:si, :ax)
              asm.cmp(:si, voice(LENGTH))
              asm.jae("rt_sample_frame_wrap")
              asm.mov(:ax, voice(NAME))
              asm.call("rt_sound_log")
              asm.label("rt_sample_frame_sample_next")
              asm.dec(:cx)
              asm.jne("rt_sample_frame_sample")
              asm.mov(voice(LPOS), :si)
              asm.mov(voice(LFRAC), :dx)
              asm.label("rt_sample_frame_skip")
              asm.add(:bx, VOICE_BYTES)
              asm.cmp(:bx, ending)
              asm.jb("rt_sample_frame_voice")
              asm.pop(:ecx)
              asm.jmp("rt_sample_frame_next")
              asm.label("rt_sample_frames_done")
              %i[esi edx ecx ebx eax].each { |register| asm.pop(register) }
              asm.ret
            end
          end
        end
      end
    end
  end
end
