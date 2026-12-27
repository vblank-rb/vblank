# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a method written at the top of a game's file that has the name of a
        # method of VBlank:
        #
        # > Your method `<name>` (<file:line>) has the same name as a method of VBlank. A call of
        # > `<name>` in `VBlank.game` runs the method of VBlank, not your method. To use your
        # > method, give it another name.
        #
        # The block of `VBlank.game` is run on the game it builds, so Ruby looks there for a method
        # before it looks at the top of a file. VBlank has many methods that no page lists, and
        # any of them takes the call in the same way.
        #
        #--
        # A warning and not an error: the game's own classes and modules still reach the method at
        # the top of the file. See RubyCompiler::GameFiles.hidden_methods.
        #++
        class HiddenGameMethod
          NAME = :hidden_game_method
          PLAIN_NAME = "a method of the game's with the name of a method of VBlank"
          TOPIC = :data

          # @param hidden [Array<RubyCompiler::GameFiles::HiddenMethod>] one for each name
          def initialize(hidden)
            @hidden = hidden
          end

          def detect(_program)
            @hidden.map { |method| Finding.new(check: NAME, severity: :warning, message: message(method), node: :program) }
          end

          private

          def message(hidden)
            "Your method `#{hidden.name}` (#{hidden.place}) has the same name as a method of VBlank. A call of " \
              "`#{hidden.name}` in `VBlank.game` runs the method of VBlank, not your method. To use your method, " \
              "give it another name."
          end
        end
      end
    end
  end
end
