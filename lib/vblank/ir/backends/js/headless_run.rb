# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class JS
        # A game run as JavaScript with no window (runtime/rg_headless.js, played by node), driven
        # and read back through the calls a test makes on Backends::Reference.
        #
        # The windowless JavaScript program prints exactly what the native one prints, line for
        # line, so everything about reading it — the variables, the lists, the picture file, the
        # sprites, the sound log, the mixer — is Computer::HeadlessRun's, and only the program it
        # plays is this one's.
        class HeadlessRun < Computer::HeadlessRun
          # Raised for something a test asks of the interpreter that the JavaScript lowering cannot
          # answer yet. The shared one's, since both are asked the same questions.
          CannotAnswer = Computer::HeadlessRun::CannotAnswer

          private

          def headless_program(program) = JS.new.build_headless(program)

          # The script is started by node from the PATH, which is what its first line asks for, and
          # Windows reads no first line.
          def program_command(script) = [{}, "node", script]
          def lowering_name = "the JavaScript lowering"
          def skip_helper_name = "skip_on_js"
        end
      end
    end
  end
end
