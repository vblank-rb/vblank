# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # A DOS program played in the emulator (HeadlessRun), and then the same buttons, pass for pass, played
        # on the interpreter — stopping at the first pass the two disagree on, about any variable, any list or
        # pool, or any pixel (CartridgeCheck says how).
        class CheckedRun < HeadlessRun
          include CartridgeCheck

          private

          # The sound log, and then the AdLib itself. A game that plays logs of AdLib writes is held to those logs (ChipLogs)
          # and plays no beep or song of notes, since the two would share the card's registers. Otherwise: the log must be the interpreter's, and the writes the card
          # was given must be what each entry of it means (ChipWrites.difference), so a write that never
          # arrived, or arrived at the wrong register, shows up in the chip and not only in the log.
          def further_difference(program, _before)
            return unless sound?

            logs = program.walk.select { |node| node.kind == :sample && node.chip_log }.to_h { |node| [node.name, node.chip_log] }
            unless logs.empty?
              return self.class.sounds_difference(@interpreter_sounds, audio_played) || ChipLogs.difference(audio_as_logged, opl_writes, logs: logs, voicing: Lowering::Sound.voicing_for(program),
                                                                                                              frames_a_second: Screen.of(program).cycles_a_second.fdiv(Screen.of(program).cycles_a_frame))
            end

            self.class.sounds_difference(@interpreter_sounds, audio_played) || ChipWrites.difference(audio_as_logged, opl_writes, frames_played: @frames_recorded,
                                                                                                 voicing: Lowering::Sound.voicing_for(program))
          end

          # The same clock on both sides, started at the same moment (#clock_at). A run told no time leaves
          # the interpreter at the moment a PC's clock starts at then (IR::Clock::UNTOLD_START). The frames
          # setting up took are told too (CartridgeCheck#prepare_interpreter).
          def prepare_interpreter(interpreter)
            super
            interpreter.clock_at(clock_given, set: clock_given_set?) if @clock_started
          end
        end
      end
    end
  end
end
