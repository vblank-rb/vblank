# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a room of many slots (ObjectRoom) does where a line makes an object and every slot is held,
    # in a game where a field can hold an object of the room. Nothing here runs before a room is
    # full, and a room no field holds objects of has none of it.
    #
    # ### Letting go of what freed objects hold
    #
    # A freed object lets go of what it holds when its slot is taken again, so a room can be full of
    # objects that only freed objects of another class still hold. So first every free slot of
    # the rooms whose objects can hold the full room's, through any number of fields, lets go of what
    # it holds, and what that frees lets go in turn, round after round until a round frees nothing.
    # A round that frees nothing is the last, so there are never more rounds than slots. Then the
    # search for a free slot runs again.
    #
    # ### Naming a loop
    #
    # Objects that hold each other in a loop keep their slots after nothing else holds them
    # (decision E). Where the room is full still, the game is about to stop, and what it stops with
    # depends on whether such a loop holds slots of the room. Every field's hold is taken off what it
    # holds, which leaves each object the holders that are no field. What has one, or was made or let
    # go of in this pass, the game can still reach, and so it can everything such an object holds, at
    # any depth. What is left is reached by none, and is held, so a loop holds it. The counts are
    # spoiled by this, which nothing reads again: the game stops either way.
    #
    # Method: trial deletion of rings of counted objects, as Nim does, run only when a room is full.
    class RoomSearch
      # Two classes' rooms or more, or one, whose objects can hold each other in a loop, and each field
      # that leads from one to the next.
      Cycle = Data.define(:rooms, :fields)

      # A room's field that holds an object of another room, or of its own.
      Field = Data.define(:room, :name) do
        def words = "`#{room.kind.name}##{name.to_s.delete('@')}` holds #{room.held_rooms(name).map(&:kind_words).join(' or ')}"
      end

      # What a slot's pass is set to once the search for a loop knows the game can reach its object.
      PASS_OF_REACHABLE = -2

      # Completes what each of +rooms+ does when full, at every stop recorded since this was last
      # called. Gives whether it declared a routine, whose body is yet to be built.
      def self.emit_full_room_code!(builder, rooms)
        declared = rooms.map { |room| new(builder, room, rooms).emit_full_room_code! }
        declared.any?
      end

      def initialize(builder, room, rooms)
        @builder = builder
        @room = room
        @rooms = rooms
        @holding = rooms_holding
        @cycles = cycles
      end

      # The stops of the room recorded since they were last asked for, completed. Gives whether a
      # routine was declared for them.
      def emit_full_room_code!
        stops = @room.remove_full_stops!
        return false if stops.empty? || @holding.empty?

        frees = @holding.any? { |each_room| !each_room.equal?(@room) }
        free_routine = frees ? routine(:freed) { let_go_of_freed! } : nil
        loop_found = @cycles.any? ? @builder.object_step_variable(:loop) : nil
        loop_routine = loop_found ? routine(:loop) { find_loop!(loop_found) } : nil
        stops.each do |stop|
          @builder.record_in_place_of(stop.body) { record_full(stop, free_routine, loop_routine, loop_found) }
        end
        frees || @cycles.any?
      end

      private

      # The rooms whose objects can hold one of the room's, through any number of fields: the room
      # itself among them where one of its objects can hold another that way.
      def rooms_holding
        found = []
        queue = [@room]
        until queue.empty?
          held = queue.shift
          @rooms.each do |each_room|
            next if found.include?(each_room) || each_room.held_rooms_by_field.each_value.none? { |rooms| rooms.include?(held) }

            found << each_room
            queue << each_room
          end
        end
        found
      end

      # The loops of classes among the rooms that can hold the room's objects, those that hold others
      # first: each a set of rooms that reach each other.
      def cycles
        looped = @holding.select { |each_room| reached_from(each_room).include?(each_room) }
        sets = looped.map { |each_room| looped.select { |other| reached_from(each_room).include?(other) && reached_from(other).include?(each_room) } }
        sets = sets.uniq { |set| set.map { |each_room| each_room.kind.name }.sort }
        sets.sort_by { |set| -sets.count { |other| reached_from(set.first).include?(other.first) } }.map { |set| Cycle.new(rooms: set, fields: fields_among(set)) }
      end

      # The rooms an object of +room+ holds objects of, through any number of fields.
      def reached_from(room)
        found = []
        queue = [room]
        until queue.empty?
          from = queue.shift
          from.held_rooms_by_field.values.flatten.each do |held|
            next if found.include?(held)

            found << held
            queue << held
          end
        end
        found
      end

      # The fields that lead from one of +set+ to one of them.
      def fields_among(set)
        set.flat_map do |each_room|
          each_room.held_rooms_by_field.filter_map { |name, rooms| Field.new(room: each_room, name: name) if rooms.any? { |held| set.include?(held) } }
        end
      end

      # The name of the room's routine +part+, declared with the body the block records.
      def routine(part, &)
        Messages::MadeNames.make(:object_room_search, part: part, room: ObjectRoom.list_base(@room.kind)).tap do |name|
          @builder.declare_room_routine(name, &)
        end
      end

      # What the game does where +stop+ is: frees what it can, looks for a slot again, and stops where
      # there is still none.
      def record_full(stop, free_routine, loop_routine, loop_found)
        return record_stops(stop, loop_routine, loop_found) unless free_routine

        @builder.call(free_routine)
        @room.search(stop.found)
        record_if(stop.found < 0) { record_stops(stop, loop_routine, loop_found) }
      end

      # The stops where the room stays full: one for each loop of classes that can hold its slots, and
      # the one for none.
      def record_stops(stop, loop_routine, loop_found)
        if loop_routine
          @builder.call(loop_routine)
          @cycles.each_with_index do |cycle, at|
            record_if(loop_found == at + 1) { @builder.record_stop(@room.full_message(stop.place, loop_words(cycle))) }
          end
        end
        @builder.record_stop(@room.full_message(stop.place))
      end

      # Records what the block records under +test+.
      def record_if(test)
        test.open_branch
        yield
        @builder.close_branch
      end

      def loop_words(cycle)
        "Objects that hold each other in a loop keep places in it: #{cycle.fields.map(&:words).join(', and ')}. Nothing " \
          "else in the game holds them. Ruby frees such a loop, but the console does not. To free the places, give one of " \
          "those fields nil or another object before the game lets go of the loop."
      end

      # Each free slot of the rooms that can hold the room's objects lets go of what it holds, until a
      # round frees nothing.
      def let_go_of_freed!
        rooms = @holding.reject { |each_room| each_room.equal?(@room) }
        rounds(rooms) do |again|
          each_slot(rooms) do |each_room, at|
            record_if(each_room.freed_and_holding(at)) do
              each_room.let_go_of_fields!(at)
              each_room.made_on[at] = ObjectRoom::PASS_HOLDING_NOTHING
              again.write_value(1)
            end
          end
        end
      end

      # +loop_found+ set to the number of the loop of classes that holds slots of the room, counting
      # from one, or to nought where none does.
      def find_loop!(loop_found)
        loop_found.write_value(0)
        subtract_field_holders!
        mark_reachable_objects!
        unreached = @builder.object_step_variable(:unreached)
        unreached.write_value(0)
        each_slot([@room]) do |room, at|
          unheld = (room.holders[at] <= 0) & (room.made_on[at] != PASS_OF_REACHABLE)
          record_if(unheld & !room.made_or_freed_in_pass(at)) { unreached.write_value(1) }
        end
        @cycles.each_with_index.reverse_each do |cycle, number|
          each_slot(cycle.rooms) do |room, at|
            record_if((unreached == 1) & (room.made_on[at] > ObjectRoom::PASS_HOLDING_NOTHING)) { loop_found.write_value(number + 1) }
          end
        end
      end

      # The hold each field has on an object is taken off it.
      def subtract_field_holders!
        each_slot(@holding) do |room, at|
          record_if(room.made_on[at] > ObjectRoom::PASS_HOLDING_NOTHING) { room.let_go_of_fields!(at) }
        end
      end

      # Each object the game can still reach is marked PASS_OF_REACHABLE, and what it holds given a holder, until
      # a round reaches nothing more.
      def mark_reachable_objects!
        rounds(@holding) do |again|
          each_slot(@holding) do |room, at|
            reached = (room.holders[at] > 0) | room.made_or_freed_in_pass(at)
            record_if((room.made_on[at] > ObjectRoom::PASS_HOLDING_NOTHING) & reached) do
              room.made_on[at] = PASS_OF_REACHABLE
              room.held_rooms_by_field.each_key do |name|
                room.each_held_slot(name, at, reads_once: true) { |held_in, slot| held_in.holders[slot] = 1 }
              end
              again.write_value(1)
            end
          end
        end
      end

      # Goes round the block, handing it a variable it sets to 1 to go round again, at most once for
      # each slot of +rooms+ and once more.
      def rounds(rooms)
        again = @builder.object_step_variable(:again)
        again.write_value(1)
        @builder.repeat(rooms.sum(&:capacity) + 1, stop_when: again == 0) do
          again.write_value(0)
          yield again
        end
      end

      # Hands the block each slot of each of +rooms+, as the room and the slot's number.
      def each_slot(rooms)
        rooms.each do |room|
          @builder.repeat(room.capacity) { |at| yield room, at }
        end
      end
    end
  end
end
