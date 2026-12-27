# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a room of objects whose size the game did not set, on a game built on the
        # plain Ruby compiler:
        #
        # > The <class> objects that the game makes as it plays and keeps after the pass live
        # > in a room of 8. It is the most of them that the game can keep at once, and it uses 128
        # > bytes of memory. To keep more or fewer, write `rooms: { RoomedBall => 16 }` on
        # > `VBlank.game`.
        #
        # Ruby keeps as many objects as memory holds. A console sets its memory aside before the
        # game starts, so the objects of a class the game keeps past a pass, or makes in a loop it
        # runs, live in a room of a fixed size, and making one more than the room holds stops the
        # game. Where the game names no size, the build picks one and says so.
        #
        #--
        # Reports from data rather than from the tree: the build made each room
        # (RubyCompiler::ObjectRoom), and PerFrameVerbs#guessed_object_rooms lists those whose size
        # the game's `rooms:` setting did not give.
        #++
        class ObjectRoomGuessed
          NAME = :object_room_guessed
          PLAIN_NAME = "a room of objects whose size the game did not set"
          TOPIC = :data

          # @param rooms [Array<RubyCompiler::ObjectRoom>] each room the game did not size
          def initialize(rooms)
            @rooms = rooms
          end

          def detect(_program)
            @rooms.map { |room| Finding.new(check: NAME, severity: :warning, message: message(room), node: :program) }
          end

          private

          def message(room)
            name = room.kind.name
            "The #{name} objects that the game makes as it plays and keeps after the pass live in a room of " \
              "#{room.capacity}. It is the most of them that the game can keep at once, and it uses " \
              "#{room.memory_bytes} bytes of memory. To keep more or fewer, write `rooms: { #{name} => " \
              "#{room.capacity * 2} }` on `VBlank.game`."
          end
        end
      end
    end
  end
end
