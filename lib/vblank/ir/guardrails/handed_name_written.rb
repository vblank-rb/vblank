# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a line that gives a new number to a method's parameter that was handed
        # one of the game's variables, when the game variable was what had to change:
        #
        # > `<name>` at <file:line> holds the game variable :<variable>, and this line gives the
        # > name a new number. This does not change :<variable>. If the game must see the change,
        # > write to where :<variable> is kept, or give the number back from the method. If not,
        # > use another name.
        #
        # A name holds a value, as everywhere in Ruby. When a method is handed the player's health
        # as `hp` and writes `hp = hp - 1`, the line moves the name `hp` to a new number and the
        # game's variable keeps its old one, so the player takes no damage. Write to the game
        # variable where the game keeps it, or return the new number from the method and set the
        # variable where the method is called. If the name was meant to move on, give it a name of
        # its own.
        #
        #--
        # A method's parameter alone: a local or a block's parameter given a new value is everyday
        # Ruby, and no such line expects the place its value was read from to change.
        #
        # A warning and not an error: the game does what Ruby says it does, and a name that moves
        # on is sometimes what was meant. It reports from data rather than from the tree, since the
        # write leaves no node behind. See Builder#record_handed_name_write.
        #++
        class HandedNameWritten
          NAME = :handed_name_written
          PLAIN_NAME = "a line that writes to a name and not to the game variable it holds"
          TOPIC = :data

          # @param writes [Array<Builder::HandedNameWrite>] one for each line
          def initialize(writes)
            @writes = writes
          end

          def detect(_program)
            @writes.map { |write| Finding.new(check: NAME, severity: :warning, message: message(write), node: :program) }
          end

          private

          def message(write)
            where = write.source ? " at #{write.source}" : ""
            "`#{write.name}`#{where} holds the game variable :#{write.variable}, and this line gives the name a new " \
              "number. This does not change :#{write.variable}. If the game must see the change, write to where " \
              ":#{write.variable} is kept, or give the number back from the method. If not, use another name."
          end
        end
      end
    end
  end
end
