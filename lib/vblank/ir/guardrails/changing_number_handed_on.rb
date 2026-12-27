# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a number that setup hands on and that the game changes later, on a game built on the
        # plain Ruby compiler:
        #
        # > game.rb:12: `@menu.selection` is 2 here, and the game changes it as it plays. The part made
        # > here keeps 2 and does not follow the change, as in Ruby. To follow the number, hand the part the
        # > object that holds it and read it where the part uses it. To keep 2 on purpose, write
        # > `@menu.selection.dup`.
        #
        # A number on a `scene` line that the scene shows in `initialize` is warned of the same way,
        # as "the scene".
        #
        # Setup is real Ruby, so a number handed to a part is copied where the line runs. Code
        # written for an older VBlank may expect the part to follow the number.
        #
        #--
        # Reports from data rather than from the tree: RubyCompiler::ChangingNumbers lists each line, and
        # says what it can and cannot see.
        #++
        class ChangingNumberHandedOn
          NAME = :changing_number_handed_on
          PLAIN_NAME = "a number handed on in setup that the game changes later"
          TOPIC = :data

          # @param handed [Array<RubyCompiler::ChangingNumbers::HandedOn>]
          def initialize(handed)
            @handed = handed
          end

          def detect(_program)
            @handed.map { |each| Finding.new(check: NAME, severity: :warning, message: message(each), node: :program) }
          end

          private

          def message(handed)
            "#{handed.place}: `#{handed.written}` is #{handed.value} here, and the game changes it as it plays. " \
              "The #{handed.made} made here keeps #{handed.value} and does not follow the change, as in Ruby. " \
              "To follow the number, hand the #{handed.made} the object that holds it, and read it where the #{handed.made} uses it. " \
              "To keep #{handed.value} on purpose, write `#{handed.written}.dup`."
          end
        end
      end
    end
  end
end
