# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Makes the table of where a game keeps the value of each of its author's names
    # (IR::NamedState), of the build that is settled. A test that plays the game reads it as
    # `game[:play].pointer.square` (Playthroughs::KeptState).
    #
    # It starts from the game block's locals and instance variables and goes on through the objects,
    # Structs, Hashes and Arrays they hold. A place the game changes gives the variable that keeps
    # it (each kind of Kinds::Variable says how, in its +kept_value+), and the rest is what setup
    # left. The names are the ones the compiler keys each variable by as it makes it (Places), so
    # nothing is read from the code a second time.
    class KeptNames
      NamedState = IR::NamedState

      # What never changes and reads back as itself. Asked of each value as `kind === value`, since
      # a value of setup's may be a BasicObject, which answers no question about itself.
      PLAIN = [Integer, Float, Symbol, String, NilClass, TrueClass, FalseClass].freeze

      # What a test reads by the sprite's own name (`game.sprite`), not as state.
      HANDLES = [DSL::Sprite, DSL::HardwareSprite, DSL::Background].freeze

      # What setup made that has no fields a test reads by name.
      NOT_PARTS = [Module, Proc, Method, Range, Set].freeze

      # The names a part's field may have: an instance variable or a member, or a Hash's key.
      FIELD_NAMES = [Symbol, String, Integer].freeze

      # +states+ and +words+ are the numbers the game gives Symbols and Strings,
      # +block_variables+ the `@` variables the game block's own code names, and
      # +local_declarations+ how many scopes of setup declare each local.
      def initialize(builder, states:, words:, block_variables:, local_declarations:)
        @builder = builder
        @block_variables = block_variables
        @local_declarations = local_declarations
        @places = builder.compiled_places
        @states = states
        @words = words
        @variables = @places.named_variables.group_by(&:first).transform_values { |found| found.map(&:last) }
        @parts = []
        @part_ids = {}.compare_by_identity
        @array_places = {}.compare_by_identity
        @rooms = []
        @room_ids = {}.compare_by_identity
        # What is still to be walked. Objects that hold each other can be many in a row, so each
        # is walked in its turn and not inside the one that holds it.
        @pending = []
      end

      def table
        add_game_block_part
        @pending.shift.call until @pending.empty?
        NamedState::Table.new(parts: parts_without_constants.freeze, rooms: @rooms.freeze, symbols: @states.keys.freeze,
                              words: @words.keys.freeze, tag_kinds: Kinds::Mixed::KIND_BY_TAG, nil_flag: Kinds::OrNil::NIL_FLAG)
      end

      # ### Asked by each kind of variable

      def unread(why = :other, asks: [], unkept: false) = NamedState::Unread.new(why: why, asks: asks, unkept: unkept)

      # The place of what +variable+ holds.
      def variable_place(variable)
        variable.respond_to?(:kept_value) ? variable.kept_value(self) : unread
      end

      # The shape an object of the class +kind+ reads back as.
      def shape_of(kind)
        return :hash if kind <= Hash

        kind <= Struct ? :struct : :object
      end

      # A slot's number +slot+, known to the build or kept in a variable.
      def slot_cell(slot)
        return slot if slot.is_a?(Integer)

        slot.is_a?(DSL::Value) && slot.handle? ? slot.name : nil
      end

      # The place of +made+, an object a local is a name for (Kinds::HeldObject).
      def held_object_place(made)
        if made.in_room?
          slot = slot_cell(made.slot_number) or return unread
          return NamedState::InRoom.new(room: room_id(made.room), slot: slot)
        end

        fields = made.fields.transform_values { |variable| variable_place(variable) }
        NamedState::ByValue.new(shape: shape_of(made.kind), class_name: RubyCompiler.class_name(made.kind), fields: fields, absent: nil)
      end

      # The place of +value+, an Array or nil as a read of the variable +variable+ gives it.
      def array_value_place(value, variable)
        case value
        when nil then NamedState::Constant.new(value: nil)
        when Kinds::OrNil then row_place(value.array, value.handle.name)
        when PooledArray then row_place(value, row_base(value, variable))
        else array_place(value)
        end
      end

      # The place of +value+, one of several objects or nil as a read of the variable +name+ gives
      # it.
      def choice_value_place(value, name)
        value = value.choice if value.is_a?(Kinds::OrNil)
        return NamedState::Constant.new(value: nil) unless value

        NamedState::OneOf.new(at: name, members: member_places(value.members))
      end

      # The number of the room +room+ in the table.
      def room_id(room)
        @room_ids[room] || begin
          id = @room_ids[room] = @rooms.size
          @rooms << nil # its fields may hold objects of its own room
          @rooms[id] = room.is_a?(PoolRoom) ? drawn_room(room) : object_room(room)
          id
        end
      end

      private

      def add_game_block_part
        @parts << nil
        fields = {}
        locals = @places.setup_locals.group_by(&:first).transform_values { |found| found.map(&:last) }
        # A local of the loop's own is no name of the game's.
        @variables.each_key { |path| locals[path.first] ||= [] if path.size == 1 && @local_declarations.key?(path.first) }
        locals.each { |name, values| note_field(fields, name, @variables[[name]], values) }
        ivars = @places.game_block_fields(@block_variables).to_h.transform_values { |value| [value] }
        @variables.each_key { |path| ivars[path.last] ||= [] if path.size == 2 && path.first == :self }
        ivars.each { |name, values| note_field(fields, name, @variables[[:self, name]], values) }
        made_names(@builder).each do |name|
          ivars[name] ||= []
          fields[name] = unread(:made_by_or_write)
        end
        note_local_and_field(fields, locals.keys | @local_declarations.keys, ivars.keys)
        @parts[0] = NamedState::Part.new(shape: :game, class_name: nil, fields: fields)
      end

      # The place of the name +name+, kept in +variables+ or holding one of +values+, what setup
      # left, noted in +fields+. Two places of one name cannot be told apart, though only one of
      # them changes.
      def note_field(fields, name, variables, values)
        found = values.uniq(&:__id__)
        two = @local_declarations.fetch(name, 0) > 1 || (variables ? variables.size > 1 : found.size > 1)
        place =
          if !two
            variables ? variable_place(variables.first) : setup_place(found.first)
          elsif variables
            unread(:two_places, asks: asks_of(variables), unkept: variables.size < 2)
          elsif found.any? { |value| setup_place(value) }
            unread(:two_places)
          end
        fields[name] = place if place
      end

      # How a test asks for the number of each of +variables+.
      def asks_of(variables) = variables.filter_map { |variable| "game.var(:#{variable.handle.name})" if variable.handle }

      # A local +name+ and an `@name` are two things, and `game[:name]` would not say which,
      # though one of them never changes.
      def note_local_and_field(fields, local_names, field_names)
        local_names.each do |name|
          field = :"@#{name}"
          next unless field_names.include?(field)

          variables = @variables[[name]] || []
          asks = [("game[:#{field}]" if fields.key?(field)), *asks_of(variables)].compact
          fields[name] = unread(:local_and_field, asks: asks, unkept: variables.empty? || !fields.key?(field))
        end
      end

      # The place of +value+, which setup left in a spot the game never gives another, or nil for
      # one with nothing in it that the game can change.
      def setup_place(value)
        return nil if PLAIN.any? { |kind| kind === value }
        return unread(:handle) if HANDLES.any? { |kind| kind === value }
        return setup_array_place(value) if Array === value
        # A Hash is read back whole or not at all: without one entry it is another Hash.
        return unread(:made_entry) if Hash === value && made_names(value).any?
        return unread(:other_keys) if Hash === value && !keys_are_names?(value)

        slot_place(value) || (part?(value) ? NamedState::SetupPart.new(part: part_id(value)) : nil)
      end

      # The fields of +object+, or the items of a Hash, that `||=` made while building
      # (Places#setup_made_places).
      def made_names(object)
        @made_names ||= @places.setup_made_places.group_by(&:first).transform_values { |found| found.map(&:last) }
        @made_names.fetch(object.__id__, [])
      end

      # Can the table hold every key of +hash+?
      def keys_are_names?(hash) = hash.keys.all? { |key| FIELD_NAMES.any? { |kind| kind === key } }

      # What a Struct or a Hash reads as where +value+ never changes.
      def constant(value)
        return unread unless PLAIN.any? { |kind| kind === value }

        NamedState::Constant.new(value: String === value ? value.dup.freeze : value)
      end

      def part?(value)
        Object === value && NOT_PARTS.none? { |kind| kind === value } && !value.class.name.to_s.start_with?("VBlank::")
      end

      # The object +value+ where setup made it and a room holds it, in a slot of its own.
      def slot_place(value)
        @builder.object_rooms.each do |room|
          slot = room.pinned_number(value) and
            return NamedState::InRoom.new(room: room_id(room), slot: slot, stamp: room.setup_slot_stamp_list(slot))
        end
        nil
      end

      # An Array the game changes is in its room, and one it never changes holds what setup left.
      def setup_array_place(array)
        return @array_places[array] if @array_places.key?(array)

        room = @places.room_held(array)
        return @array_places[array] = array_place(room) if room

        items = []
        @pending << -> { array.each { |item| items << (setup_place(item) || constant(item)) } }
        @array_places[array] = NamedState::SetupArray.new(items: items)
      end

      # The number of the part +object+ in the table. Its fields are filled in its turn.
      def part_id(object)
        @part_ids[object] || begin
          id = @part_ids[object] = @parts.size
          shape = shape_of(object.class)
          fields = {}
          @parts << NamedState::Part.new(shape: shape, class_name: (RubyCompiler.class_name(object.class) unless shape == :hash), fields: fields)
          @pending << -> { add_part_fields(fields, object, shape) }
          id
        end
      end

      def add_part_fields(fields, object, shape)
        setup = shape == :hash ? object : Kinds::MadeVariable.fields_of(object)
        written = written_fields.fetch(object, {})
        made = made_names(object)
        names = (setup.keys | written.keys | made).select { |name| FIELD_NAMES.any? { |kind| kind === name } }
        names.each do |name|
          variables = written[name]
          place =
            if made.include?(name) then unread(:made_by_or_write)
            elsif variables then variable_place(variables.first)
            else
              setup_place(setup[name]) || (constant(setup[name]) if %i[struct hash].include?(shape) && setup.key?(name))
            end
          place = present_place(written, name, place) if shape == :hash
          fields[name] = place if place
        end
      end

      # The variables of each object's fields that the game changes, by name, found in one pass
      # over the game's places.
      def written_fields
        @written_fields ||= @variables.each_with_object({}.compare_by_identity) do |(path, variables), written|
          next if path.size < 2

          owner = @places.part_at(path[0...-1])
          (written[owner] ||= {})[path.last] ||= variables unless nil.equal?(owner)
        end
      end

      # A key a Hash may lack is kept beside a flag that says whether it has it
      # (Places::HashPresent).
      def present_place(written, key, place)
        flag = written[Places::HashPresent.new(key)]
        flag && place ? NamedState::Present.new(flag: variable_place(flag.first), holds: place) : place
      end

      # The parts, without the fields of the game block and of objects that hold nothing the game
      # can change: such a name is not kept. A Struct and a Hash keep every field, since one is
      # read back whole.
      def parts_without_constants
        changes = changing_parts
        @parts.each_with_index.map do |part, id|
          next part if id.positive? && %i[struct hash].include?(part.shape)

          part.with(fields: part.fields.select { |_, place| changes?(place, changes) }.freeze)
        end
      end

      # Which parts hold something the game can change, in them or in what they hold: found from
      # those that hold it themselves, back through what holds them.
      def changing_parts
        holders = Array.new(@parts.size) { [] }
        @parts.each_with_index do |part, id|
          part.fields.each_value { |place| each_place_under(place) { |found| holders[found.part] << id if NamedState::SetupPart === found } }
        end
        changes = @parts.map { |part| part.fields.each_value.any? { |place| changes?(place, []) } }
        queue = changes.each_index.select { |id| changes[id] }
        until queue.empty?
          holders[queue.shift].each do |id|
            next if changes[id]

            changes[id] = true
            queue << id
          end
        end
        changes
      end

      def changes?(place, changes)
        each_place_under(place) do |found|
          case found
          when NamedState::Constant, NamedState::SetupArray then next
          when NamedState::SetupPart then return true if changes[found.part]
          else return true
          end
        end
        false
      end

      # Yields +place+ and, for an Array setup made, the place of each item, however deep.
      def each_place_under(place)
        seen = {}.compare_by_identity
        queue = [place]
        until queue.empty?
          found = queue.shift
          yield found
          next unless NamedState::SetupArray === found && !seen.key?(found.items)

          seen[found.items] = true
          queue.concat(found.items)
        end
      end

      def array_place(room)
        case room
        when DrawnArray
          pool = room.pool
          NamedState::DrawnArray.new(room: room_id(room.room), head: pool.head_var, next_list: pool.next_list, active: pool.active_list)
        when PooledArray then row_place(room, room.base.is_a?(DSL::Value) ? room.base.name : room.base)
        else list_array_place(room)
        end
      end

      # Where the row of the Array +array+ that the variable +variable+ holds starts. With one row
      # and no nil, the game never stores it, and it is 0.
      def row_base(array, variable)
        return 0 if array.pool.one_row? && !variable.or_nil?

        array.base.is_a?(DSL::Value) ? array.base.name : array.base
      end

      def row_place(array, base)
        pool = array.pool
        NamedState::RowArray.new(base: base, one_row: pool.one_row?, rows: pool.list.name, kind: pool.kind,
                                 size: array.known_size, size_at: pool.size_place(0), items_at: pool.item_place(0, 0),
                                 absent_at: (pool.absent_place(0, 0) if pool.or_nil?))
      end

      # An Array kept in lists of its own (ArrayRoom): its items, then the list that says which are
      # nil and the one that says each one's kind, where it has them.
      def list_array_place(room)
        return NamedState::ListArray.new(items: nil, kind: nil) if room.kind.nil?
        return unread(:handle) if room.handles?
        return unread(:words_with_numbers) if (room.words? || room.mixed_words?) && room.slot_count.positive?

        names = room.list_names.dup
        items = names.shift or return unread
        absent = names.shift if room.or_nil?
        tags = names.shift if room.lists_kinds?
        NamedState::ListArray.new(items: items, kind: tags ? :mixed : room.kind, absent: absent, tags: tags,
                                  room: (room_id(room.object_room) if room.kind == :object))
      end

      def member_places(members)
        members.filter_map do |member|
          case member
          when Choices::Slots then NamedState::Member.new(first: member.first, count: member.room.capacity, holds: room_id(member.room))
          when Choices::Part then NamedState::Member.new(first: member.first, count: 1, holds: setup_place(member.object) || unread)
          end
        end
      end

      # The room of a class's objects (ObjectRoom).
      def object_room(room)
        fields = room.field_kinds.to_h { |name, kind| [name, object_room_field(room, name, kind)] }
        NamedState::Room.new(shape: shape_of(room.kind), class_name: RubyCompiler.class_name(room.kind), capacity: room.capacity, fields: fields)
      end

      def object_room_field(room, name, kind)
        return NamedState::RoomField.new(kind: :nil) unless kind

        lists = room.field_list_names(name)
        return NamedState::RoomField.new(kind: :unread, why: :other) unless lists.values
        return NamedState::RoomField.new(kind: :unread, why: :words_with_numbers) unless lists.slots.empty?

        NamedState::RoomField.new(
          kind: lists.kinds ? :mixed : kind, values: lists.values, absent: lists.is_nil, tags: lists.kinds,
          held: (room_id(@builder.object_room_of(room.held_kinds.fetch(name))) if kind == :object),
          members: (member_places(@builder.choices.members_at(room.field_site(name))) if kind == :choice)
        )
      end

      # The room of the things of an Array drawn as sprites (PoolRoom): every field a number.
      def drawn_room(room)
        pool = room.pool
        fields = room.kind.members.to_h do |name|
          tag = room.tag_field(name) if room.mixed?(name)
          kind = room.field_kinds.fetch(name)
          kind = room.mixed_place?(name) ? :mixed_place : :mixed if tag
          [name, NamedState::RoomField.new(kind: kind, values: pool.field_list(name), tags: tag && pool.field_list(tag),
                                           removed: room.removed_list_name(name), removed_tags: tag && room.removed_list_name(tag))]
        end
        # Two classes that nothing tells apart share a pool, which keeps no thing's class.
        NamedState::Room.new(shape: :struct, class_name: (RubyCompiler.class_name(room.kind) if room.classes.size == 1), capacity: pool.capacity, fields: fields)
      end
    end
  end
end
