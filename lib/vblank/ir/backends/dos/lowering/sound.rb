# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          ### Sound, lowered for a PC
          #
          # Each sound statement writes the registers its entry of the interpreter's sound log
          # means (ChipWrites) to the AdLib one by one (Runtime::Sound, rt_opl_write), and
          # then the entry's number added to the program's own sound log (rt_sound_log), which a run reads
          # back as the interpreter's words (#sound_entries). Mixed into Lowering.
          module Sound
            STATEMENT_KINDS = %i[enable_sound beep].freeze

            # Whether +program+ makes any sound this build plays.
            def self.used_by?(program) = program.walk.any? { |node| STATEMENT_KINDS.include?(node.kind) }

            # Every entry of the sound log the program can write, by the number it writes.
            def sound_entries = @sound_entries.dup

            private

            def prepare_sound
              @sound_entries = []
              @sound_entry_numbers = {}
              @defined_sounds = @program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
            end

            def emit_sound_statement(node)
              case node.kind
              when :enable_sound then emit_enable_sound
              when :beep then emit_beep(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # Reference#exec_enable_sound.
            def emit_enable_sound = emit_sound_entry([:enabled])

            # Reference#exec_beep: the beep resolved as the interpreter resolves it, struck, and then faded
            # by the runtime, a step of loudness every few 64ths of a second.
            def emit_beep(node)
              effect = VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                                                      volume: node.volume, defined: @defined_sounds)
              emit_sound_entry([:beep, effect]) do
                emit_runtime_call("rt_sound_fade_start", Build.int(effect.volume), Build.int(ChipWrites.fade_step(effect)),
                                  Build.int(ChipWrites.key_up_byte(effect)))
              end
            end

            # +entry+'s writes, anything the block adds, then its number into the sound log.
            def emit_sound_entry(entry)
              @asm.push(:ebx)
              ChipWrites.for_entry(entry).each do |write|
                @asm.mov(:al, write.register)
                @asm.mov(:bl, write.value)
                @asm.call("rt_opl_write")
              end
              yield if block_given?
              @asm.push(:eax)
              @asm.mov(:eax, sound_entry_number(entry))
              @asm.call("rt_sound_log")
              @asm.pop(:eax)
              @asm.pop(:ebx)
            end

            # The number the program's sound log keeps +entry+ as, the next one the first time.
            def sound_entry_number(entry) = @sound_entry_numbers[entry] ||= (@sound_entries << entry).size - 1
          end
        end
      end
    end
  end
end
