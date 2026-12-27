# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about an Array that game code adds to and that names no `capacity:`, on a game built
        # on the plain Ruby compiler:
        #
        # > The game adds items to the Array `trail`, so the console sets aside room for 16 of them. It
        # > is the most that the Array can hold, and it uses 64 bytes of memory. To give it more or less
        # > room, write `Array.new(capacity: 32)` where it is made.
        #
        # Ruby grows an Array for as long as there is memory. A console sets its memory aside before the
        # game starts, so an Array has a room of a fixed size, and one item more stops the game. Where
        # the game names no size, the build picks one and says so.
        #
        #--
        # Reports from data rather than from the tree: the build made each room
        # (RubyCompiler::ArrayRoom), and PerFrameVerbs#guessed_array_rooms lists those it guessed.
        #++
        class ArrayRoomGuessed
          NAME = :array_room_guessed
          PLAIN_NAME = "an Array whose room the game did not set"
          TOPIC = :data

          # @param rooms [Array<RubyCompiler::ArrayRoom>] each Array the game adds to and did not size
          def initialize(rooms)
            @rooms = rooms
          end

          def detect(_program)
            @rooms.map { |room| Finding.new(check: NAME, severity: :warning, message: message(room), node: :program) }
          end

          private

          def message(room)
            "The game adds items to the Array `#{room.written}`, so the console sets aside room for #{room.capacity} of them. " \
              "It is the most that the Array can hold, and it uses #{room.memory_bytes} bytes of memory. To give it more or " \
              "less room, write `Array.new(capacity: #{room.capacity * 2})` where it is made."
          end
        end
      end
    end
  end
end
