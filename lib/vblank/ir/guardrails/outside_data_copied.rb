# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about big data outside the game that setup reads and that is not frozen, on a game built on the plain
        # Ruby compiler:
        #
        # > Setup reads `FACTS`, which holds 200000 objects and is not frozen. The build copies it each time it builds
        # > the game again, and this takes time. To fix this, freeze it where it is made: `.freeze`, or
        # > `JSON.parse(text, freeze: true)` for data that is read from a file.
        #
        # The compiler can run setup more than once, and puts back what setup changed outside the game
        # first. To know what changed it copies what setup can reach, and a frozen object, which
        # cannot change, it does not copy.
        #
        #--
        # What setup changed is put back by RubyCompiler::OutsideState.
        # Reports from data rather than from the tree: RubyCompiler::OutsideState#copied_data.
        #++
        class OutsideDataCopied
          NAME = :outside_data_copied
          PLAIN_NAME = "big data outside the game that is not frozen"
          TOPIC = :data

          # @param copied [Array<RubyCompiler::OutsideState::CopiedData>]
          def initialize(copied)
            @copied = copied
          end

          def detect(_program)
            @copied.map { |data| Finding.new(check: NAME, severity: :warning, message: message(data), node: :program) }
          end

          private

          def message(data)
            "Setup reads #{data.words}, which holds #{data.objects} objects and is not frozen. The build copies it each time " \
              "it builds the game again, and this takes time. To fix this, freeze it where it is made: `.freeze`, or " \
              "`JSON.parse(text, freeze: true)` for data that is read from a file."
          end
        end
      end
    end
  end
end
