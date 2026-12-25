# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Which memory the lists that hold more than one Array are kept in, from the `fast:` those
    # Arrays are given.
    #
    # An Array of objects holds no more than which slot each one is: the objects themselves, the
    # fields the game reads and writes, are the lists of their class's room (ObjectRoom). Arrays
    # that one place may hold in turn are rows of one list (ArrayPool). So what such an Array asks
    # of the memory is asked of those lists, and they are part of it where a message counts or names
    # it.
    #
    # Method: our own. It follows what an Array's `fast:` reaches, forced by the compiler keeping
    # one Array in several lists, and several Arrays in one list.
    module ArrayMemory
      # What one Array asks: what its `Array.new` was given (ArraySettings::Given), and its name in
      # a message.
      Ask = Data.define(:given, :name)

      # An Array of objects that asks, with the classes of the objects it holds.
      ObjectAsk = Data.define(:given, :name, :classes)

      module_function

      # Gives the lists of the program +builder+ built the memory their Arrays ask. Run once every
      # line is walked, so every room, every row and every list of one is in the program.
      def set_memory_of_lists(builder)
        # The rows of objects, which no line makes a list of, get their Array's `fast:` here.
        builder.keeping_array_settings { ArraySettings.pass_fast_to_rows(builder.console) }
        of_rooms = room_asks(builder)
        of_pools = pool_asks(builder)
        return if of_rooms.empty? && of_pools.empty? && builder.lists_beside.empty?

        statements = builder.program.walk.select { |node| node.kind == :list_new }
        of_rooms.each do |room, asks|
          refuse_two_answers!(builder, asks, "Both Arrays hold #{room.kind.name} objects. " \
                                    "The console keeps all the objects of one Struct together, in one memory.")
          set_fast_on_lists(builder, statements, room.list_names, asks, words: asks.first.name.to_s, struct: room.kind.name)
        end
        of_pools.each do |pool, asks|
          refuse_two_answers!(builder, asks, "The console keeps the Arrays one name can hold together, in one memory.")
          names = pool.names.first(3).join("` and `")
          set_fast_on_lists(builder, statements, pool.list_names, asks, words: "the Arrays `#{names}`", several: true)
        end
        # Last, since what an Array's own list asks is known by now.
        builder.lists_beside.each { |name, main| set_fast_on_list_beside(builder, statements, name, main) }
      end

      # The list +name+, kept beside an Array whose list is +main+, asks what that one does, and is
      # part of the Array where a message counts or names it.
      private def set_fast_on_list_beside(builder, statements, name, main)
        made = statements.find { |node| node.name == main && !node.fast.nil? } or return

        statements.each { |node| node.set_operand(:fast, made.fast) if node.name == name }
        part = builder.array_part(main)
        words = part ? part.words : builder.collections_from_arrays.fetch(main).to_s
        builder.note_array_part(name, words, several: part ? part.several : false)
        builder.note_collection_line(name, builder.collection_line(main) || made.source)
      end

      # Each class's room that an Array given `fast:` holds objects of, with what those Arrays ask:
      # what setup holds in one, and one the game fills as it plays (ObjectArrayRoom), whose objects
      # setup does not show.
      private def room_asks(builder)
        return [] if builder.object_rooms.empty?

        places = builder.compiled_places
        filled = places.array_rooms.grep(ObjectArrayRoom).to_h { |room| [room.array, room] }.compare_by_identity
        arrays = places.setup_arrays
        asks = arrays.filter_map do |array|
          given = builder.compiled_array_settings(array)
          next if given.fast.nil?

          room = filled[array]
          classes = [*array.map(&:class), *room&.object_room&.kind].uniq
          ObjectAsk.new(given: given, classes: classes, name: name_of(builder, array, room))
        end
        builder.object_rooms.filter_map do |room|
          of_room = asks.select { |ask| ask.classes.include?(room.kind) }
          [room, of_room] unless of_room.empty?
        end
      end

      # Each list of rows that one of its Arrays was given `fast:` for, with what those Arrays ask.
      private def pool_asks(builder)
        builder.array_pools.all_pools.filter_map { |pool| [pool, pool.memory_asks] unless pool.memory_asks.empty? }
      end

      # The words a message has for +array+: those of its list of items where it has one.
      private def name_of(builder, array, room)
        (room && builder.collections_from_arrays[room.items_list_name]) ||
          builder.compiled_places.written_array_name(array) || "the Array of objects"
      end

      # Arrays kept together are in one memory. The Advance alone has two to pick from.
      private def refuse_two_answers!(builder, asks, why)
        return unless builder.console.name == Console::ADVANCE.name

        first = asks.first
        other = asks.find { |ask| ask.given.fast != first.given.fast } or return

        raise Refused.at(other.given.line,
                         "`fast: #{other.given.fast}` on `#{other.name}`, beside `fast: #{first.given.fast}` on `#{first.name}`,",
                         why: why,
                         fix: "To fix this, give both Arrays the same `fast:`, or remove it from one of them.")
      end

      # Every statement that makes one of the lists +names+ asks what +asks+ do, the copies that
      # make one empty again with it.
      private def set_fast_on_lists(builder, statements, names, asks, words:, struct: nil, several: false)
        given = asks.first.given
        made = names.to_set
        statements.each { |node| node.set_operand(:fast, given.fast) if made.include?(node.name) }
        names.each do |list|
          builder.note_array_part(list, words, struct: struct, several: several)
          builder.note_collection_line(list, given.line)
        end
      end
    end
  end
end
