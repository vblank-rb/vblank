# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # The check of what a console logged in a pass the run stopped or halted in
      # (UnendedPassSounds#unended_pass). The interpreter is moved on as many times as the console
      # moved its sound on, taking up nothing that pass asked for with no call, and the entries
      # left out of the console's log must be the first it then logs: all of those the finished
      # steps made, and no more than the begun ones make. So a request taken up before its pass
      # ended, a wrong note, a missing one and one too many all differ, and so does a sound moved
      # on more often than the screen frames of the pass allow (twice in a blank).
      #
      # A sound moved on less often than it could be is not found: a console leaves it alone while
      # a sound statement runs, for as many frames as that takes.
      #
      # Where the steps read the music's volume as the game keeps it, each is played at what the
      # interpreter's game wrote by the same count of writes as the console had made. So a volume
      # written at another point between two writes is not found: the interpreter's code takes no
      # time within a pass.
      #
      # ### A sound asked for `now: true`
      #
      # The interpreter runs a pass's code before it plays the pass's time. With no driver's
      # timer its call is made already, then, and the steps the console took before its own call
      # would hear that sound. So a pass whose call came after a step of it had begun is left
      # unheld: a wrong note in it is left to the sound chips alone. A pass whose calls all came
      # before its first step is held like any other.
      #
      # On a driver's timer the two consoles differ. A PlayStation's call is stamped with its own
      # moment, for the first wake after it to take up, so the interpreter drops only what the
      # pass asked for with no call, and every pass is held. A Genesis's call reaches the sound at
      # the call itself, and the interpreter, moved on after the run, has made it before every one
      # of those wakes: held so, a right game whose call comes after the long part of its pass
      # fails. So there every pass with a call is left unheld, compared with the chips alone.
      #
      # How often the sound was moved on is checked for every pass.
      #
      # Included after CartridgeCheck, whose #after_interpreter_run it answers.
      module UnendedPassCheck
        private

        def after_interpreter_run(interpreter)
          @call_in_unended_pass = interpreter.sound_call_in_stopped_pass?
          @level_writes_made = interpreter.level_writes.size
          @past_run_end = unended_pass && interpreter.play_sound_past_run_end(steps: unended_pass.steps_begun,
                                                                              done: unended_pass.steps_done,
                                                                              frames: unended_pass.frames,
                                                                              level_writes_before: unended_pass.level_writes_before)
        end

        def unended_pass_difference
          pass = unended_pass or return
          written = pass.level_writes_before&.last.to_i
          if written > @level_writes_made
            return "the #{self.class.lowered_side} wrote the music's volume #{written} times, the game #{@level_writes_made}"
          end

          unless @past_run_end
            return "in the pass the run stopped in, the #{self.class.lowered_side} moved its sound on #{pass.steps_begun} times in " \
                   "#{pass.frames} screen frames, more than they allow"
          end
          return if @call_in_unended_pass && pass.call_unheld

          left_out = in_interpreter_words(pass.entries)
          wanted = @past_run_end.begun.take(left_out.size.clamp(@past_run_end.done.size, @past_run_end.begun.size))
          difference = self.class.sounds_difference(wanted, left_out)
          difference && "in the pass the run stopped in, past the #{audio_played.size} entries of the passes before it, #{difference}"
        end
      end
    end
  end
end
