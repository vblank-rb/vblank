# frozen_string_literal: true

require_relative "../../../messages/outside_program" # Which node is needed, and how to get it

module VBlank
  module IR
    module Backends
      class JS
        # Runs the windowless program (JS#build_headless) with node, the JavaScript a machine runs
        # without a browser. Only the tests need it: a page needs nothing but a browser.
        module Node
          # Raised when node is not there, does not run or is too old.
          class Error < StandardError; end

          module_function

          # The installed node's version, refusing a node that cannot be used
          # (Messages::OutsideProgram::NODE).
          def version
            Messages::OutsideProgram::NODE.find!.version
          rescue Messages::OutsideProgram::Unusable => e
            raise Error, e.message
          end

          # Runs +script+ with node, handing it +args+ and feeding it +input+, and gives back what
          # it printed. It is Computer::ProgramRun's runner with node as the program, so a
          # script is held to everything a C program is: stopped after +seconds+, stopped if it
          # prints more than Computer::ProgramRun::MOST_PRINTED_BYTES, and its ending read the same way —
          # IR::ProgramError for a game that went wrong, Computer::Error for anything else.
          def run_program(script, args: [], input: "", seconds: 60)
            Computer::ProgramRun.run("node", args: [script, *args], input: input, seconds: seconds)
          end
        end
      end
    end
  end
end
