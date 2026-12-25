# frozen_string_literal: true

module VBlank
  module Playthroughs
    # Reads the state of a running game by the names its author gave it, from the table made of its
    # build (IR::NamedState). A value comes back as Ruby holds it at that moment: a number, a
    # Symbol, a String, true, false or nil, an Array, a Hash, a Struct of the game's own class, or,
    # for any other object, its fields (KeptState).
    #
    # Everything read is a copy, whole before it is given: a test reads again after a step.
    #
    # ### How objects that hold each other are read
    #
    # Objects can hold each other, and a chain of them can be long. So an Array, a Hash, a Struct
    # or an object is made empty, filled in its turn and not inside the one that holds it, and
    # made once for a read. The names that lead to a value are a chain, each link the one before
    # and a step, written out only for a message (Playthroughs.written_path).
    class KeptReader
      NamedState = IR::NamedState

      def initialize(game, table)
        @game = game
        @table = table
        @moment = [game.__id__, game.passes].freeze
        @copies = {}
        @fills = []
      end

      # The value of the game block's name +name+.
      def [](name)
        fields = @table.parts.fetch(0).fields
        found = Playthroughs.field_named(fields.keys, name) or Playthroughs.refuse_unkept!(nil, name, fields.keys)
        read = value(fields.fetch(found), [nil, found])
        @fills.shift.call until @fills.empty?
        read
      end

      private

      # The value at +place+, which the names of +trail+ lead to.
      def value(place, trail)
        case place
        when NamedState::Number then number(place, trail)
        when NamedState::Constant then place.value.is_a?(String) ? place.value.dup : place.value
        when NamedState::SetupPart then setup_part(place.part, trail)
        when NamedState::ByValue then by_value(place, trail)
        when NamedState::InRoom then setup_room_object(place, trail)
        when NamedState::OneOf then one_of(place.members, at(place.at, trail), trail)
        when NamedState::ListArray then list_array(place, trail)
        when NamedState::RowArray then row_array(place, trail)
        when NamedState::DrawnArray then drawn_array(place, trail)
        when NamedState::SetupArray then setup_array(place, trail)
        when NamedState::Present then value(place.holds, trail)
        when NamedState::Unread then refuse_unread!(trail, place)
        end
      end

      # ### Numbers

      def number(place, trail)
        return nil if place.absent && !at(place.absent, trail).zero?
        return mixed(place, trail) if place.kind == :mixed

        number = at(place.at, trail)
        case place.kind
        when :state then @table.symbols.fetch(number)
        when :words then word(number)
        when :flag then number == place.nil_number ? nil : !number.zero?
        when :fraction then number.to_f
        else number
        end
      end

      # A place that holds values of more than one kind, the byte beside its number saying which.
      def mixed(place, trail) = of_kind(@table.tag_kinds.fetch(at(place.tag, trail)), raw_at(place.at, trail))

      # The value the number +number+, stored as it is, stands for as a value of +kind+.
      def of_kind(kind, number)
        case kind
        when :flag then !number.zero?
        when :number then number
        when :nil then nil
        when :words then word(number)
        when :state then @table.symbols.fetch(number)
        when :fraction then number.fdiv(1 << DSL::Fraction::DEFAULT_BITS)
        end
      end

      def word(number) = @table.words.fetch(number)&.to_s&.dup

      # The number at +cell+, a variable's name or an Item, in the game's units.
      def at(cell, trail)
        return @game.list(cell.list).fetch(cell.at) if cell.is_a?(NamedState::Item)

        refuse_unread!(trail) unless @game.var?(cell)
        @game.var(cell)
      end

      # The number at +cell+ as the game stores it. A list of values of more than one kind is one
      # of whole numbers, so it reads as stored.
      def raw_at(cell, trail)
        return at(cell, trail) if cell.is_a?(NamedState::Item)

        refuse_unread!(trail) unless @game.var?(cell)
        @game.raw_var(cell)
      end

      def slot_of(slot, trail) = slot.is_a?(Integer) ? slot : at(slot, trail)

      # ### Objects

      # An object, a Struct or a Hash setup made.
      def setup_part(id, trail)
        identity = [:part, id]
        @copies[identity] || begin
          part = @table.parts.fetch(id)
          whole(part, trail, identity) ||
            object(part.class_name, part.fields.keys, trail, identity) { |name| value(part.fields.fetch(name), [trail, name]) }
        end
      end

      # An object the game keeps by value, a variable for each field.
      def by_value(place, trail)
        return nil if place.absent && !at(place.absent, trail).zero?

        identity = [:value, Playthroughs.written_path(trail)]
        @copies[identity] || whole(place, trail, identity) ||
          object(place.class_name, place.fields.keys, trail, identity) { |name| value(place.fields.fetch(name), [trail, name]) }
      end

      # An object setup made that a room holds. Where the game let go of it, its slot can hold
      # another object, so it is read only while the slot was not let go or taken.
      def setup_room_object(place, trail)
        slot = slot_of(place.slot, trail)
        if place.stamp && @game.list(place.stamp).fetch(slot).positive?
          refuse!(trail, "The game let go of that object, so another can be in its place now, and which it is cannot " \
                         "be told. Read it by a name the game still gives it.")
        end
        room_object(place.room, slot, trail)
      end

      # The object in slot +slot+ of the room +id+, or nil where the slot is no slot.
      def room_object(id, slot, trail)
        return nil if slot.negative?

        identity = [:room, id, slot]
        return @copies[identity] if @copies.key?(identity)

        room = @table.rooms.fetch(id)
        read = ->(name) { room_field(room, name, slot, [trail, name]) }
        if room.shape == :struct && room.fields.each_value.none? { |field| field.kind == :unread }
          klass = struct_class(room.class_name, room.fields.keys)
          return struct_copy(klass, identity, &read) if klass
        end
        object(room.class_name, room.fields.keys, trail, identity, &read)
      end

      # A Struct or a Hash setup made or kept by value, whole, or nil for an object, a Struct
      # whose class cannot be found, and either with a field that cannot be read.
      def whole(shape, trail, identity)
        fields = shape.fields
        return nil unless %i[struct hash].include?(shape.shape) && fields.each_value.none?(NamedState::Unread)
        return hash_copy(fields, trail, identity) if shape.shape == :hash

        klass = struct_class(shape.class_name, fields.keys) or return nil
        struct_copy(klass, identity) { |name| value(fields.fetch(name), [trail, name]) }
      end

      def hash_copy(fields, trail, identity)
        copy = @copies[identity] = {}
        @fills << lambda do
          fields.each do |name, place|
            next if place.is_a?(NamedState::Present) && !value(place.flag, [trail, name])

            copy[name] = value(place, [trail, name])
          end
        end
        copy
      end

      # A Struct of +klass+, each member the block's value for it. It is written by Ruby's own
      # write of a member, since the game's class may have its own `initialize` and writers, which
      # would run the game's code on a copy made for a test.
      def struct_copy(klass, identity)
        copy = @copies[identity] = klass.allocate
        write = Struct.instance_method(:[]=)
        @fills << -> { klass.members.each { |name| write.bind_call(copy, name, yield(name)) } } # rubocop:disable VBlank/ReachAround -- see above
        copy
      end

      # The game's own class named +name+, or nil.
      def game_class(name)
        return nil unless name && ::Object.const_defined?(name)

        klass = ::Object.const_get(name)
        klass if klass.is_a?(Class)
      end

      # The game's own class of Struct named +name+ with the members +members+, or nil.
      def struct_class(name, members)
        klass = game_class(name)
        klass if klass && klass < Struct && klass.members == members
      end

      # The copy of an object of the class named +class_name+, the block reading each of the
      # fields +names+. A field that cannot be read is refused when it is asked for, and not the
      # whole object.
      def object(class_name, names, trail, identity)
        fields = {}
        copy = @copies[identity] = KeptState.new(fields, names, game_class(class_name), trail, @moment, identity)
        @fills << lambda do
          names.each do |name|
            fields[name] = yield(name)
          rescue Unreadable => e
            fields[name] = e
          end
        end
        copy
      end

      # The field +name+ of the object in slot +slot+ of +room+. A slot past the room's last is a
      # thing taken out of its Array, whose fields are kept apart.
      def room_field(room, name, slot, trail)
        field = room.fields.fetch(name)
        values = field.values
        tags = field.tags
        if slot >= room.capacity && field.removed
          values = field.removed
          tags = field.removed_tags
          slot -= room.capacity
        end
        at_slot = ->(list) { list && NamedState::Item.new(list: list, at: slot) }

        case field.kind
        when :nil then nil
        when :unread then refuse_unread!(trail, NamedState::Unread.new(why: field.why))
        when :object then room_object(field.held, at(at_slot.(values), trail), trail)
        when :choice then one_of(field.members, at(at_slot.(values), trail), trail)
        when :mixed_place
          # The pool keeps it as a fraction, a whole number among them.
          number = at(at_slot.(values), trail)
          @table.tag_kinds.fetch(at(at_slot.(tags), trail)) == :fraction ? number.to_f : number.to_i
        else
          number(NamedState::Number.new(kind: field.kind, at: at_slot.(values), absent: at_slot.(field.absent),
                                        tag: at_slot.(tags), nil_number: (@table.nil_flag if field.kind == :flag)), trail)
        end
      end

      # One of several objects, by its number +number+.
      def one_of(members, number, trail)
        member = members.find { |each| number >= each.first && number < each.first + each.count }
        return nil unless member

        member.holds.is_a?(Integer) ? room_object(member.holds, number - member.first, trail) : value(member.holds, trail)
      end

      # ### Arrays

      # An Array setup made that the game never changes.
      def setup_array(place, trail)
        identity = [:array, place.items.__id__]
        @copies[identity] || begin
          refuse_unreadable_items!(place, trail)
          copy = @copies[identity] = []
          @fills << -> { place.items.each_with_index { |item, index| copy << value(item, [trail, index]) } }
          copy
        end
      end

      # Refused before the Array is made, so that the field that holds it is refused and not the
      # whole object the field is in.
      def refuse_unreadable_items!(array, trail)
        queue = [[array, trail]]
        seen = {}
        until queue.empty?
          place, path = queue.shift
          refuse_unread!(path, place) if place.is_a?(NamedState::Unread)
          next unless place.is_a?(NamedState::SetupArray) && !seen[place.items.__id__]

          seen[place.items.__id__] = true
          queue.concat(place.items.each_with_index.map { |item, index| [item, [path, index]] })
        end
      end

      def list_array(place, trail)
        return [] unless place.items

        items = @game.list(place.items)
        absent = place.absent && @game.list(place.absent)
        tags = place.tags && @game.list(place.tags)
        Array.new(items.size) do |index|
          next nil if absent && !absent[index].zero?

          case place.kind
          when :object then room_object(place.room, items[index], [trail, index])
          when :mixed then of_kind(@table.tag_kinds.fetch(tags[index]), items[index])
          when :flag then !items[index].zero?
          when :state then @table.symbols.fetch(items[index])
          when :words then word(items[index])
          when :fraction then items[index].to_f
          else items[index]
          end
        end
      end

      def row_array(place, trail)
        base = place.base
        if base.is_a?(Symbol)
          number = at(base, trail)
          return nil if number.negative?

          base = place.one_row ? 0 : number
        end
        return [] unless place.kind

        rows = @game.list(place.rows)
        Array.new(place.size || rows.fetch(base + place.size_at)) do |index|
          next nil if place.absent_at && !rows[base + place.absent_at + index].zero?

          number = rows.fetch(base + place.items_at + index)
          place.kind == :number ? number : of_kind(place.kind, number)
        end
      end

      # The things of an Array drawn as sprites, in the Array's order.
      def drawn_array(place, trail)
        following = @game.list(place.next_list)
        active = @game.list(place.active)
        slot = at(place.head, trail)
        things = []
        # A chain is as long as the pool at most.
        following.size.times do
          break if slot == DSL::Pool::NONE

          things << room_object(place.room, slot, [trail, things.size]) unless active[slot].zero?
          slot = following[slot]
        end
        things
      end

      # ### Refusals

      def refuse_unread!(trail, unread = nil)
        refuse_made_later!(trail, unread.why) if %i[made_by_or_write made_entry].include?(unread&.why)

        reason = case unread&.why
                 when :two_places then two_places_reason(unread)
                 when :local_and_field then local_and_field_reason(unread)
                 when :handle then "It holds a sprite or a background. To read a sprite, use `game.sprite` with the sprite's name."
                 when :words_with_numbers then "It holds text with numbers in it. To read a number of it, use `game.var`."
                 when :other_keys then other_keys_reason
                 else "What it holds cannot be read by name yet. To read it, use `game.var`."
                 end
        refuse!(trail, reason)
      end

      # What `||=` makes is nil until its line runs, and the game keeps nothing that tells a test
      # whether it has. The game block's own `@` name is written as the author wrote it.
      def refuse_made_later!(trail, why)
        link, step = trail
        name = link ? Playthroughs.written_path(trail) : step.to_s
        is = why == :made_entry ? "has an entry made" : "is made"
        raise Unreadable, "`#{name}` #{is} as the game plays, with `||=`, and cannot be read yet."
      end

      def two_places_reason(unread)
        asks = unread.asks.empty? ? "use `game.var`" : "use #{quoted(unread.asks)}"
        unkept = " One that never changes as the game plays is not kept: test it in plain Ruby." if unread.unkept
        "Two places of the game have that name, so it cannot be told which you mean. To read one, #{asks}.#{unkept}"
      end

      def local_and_field_reason(unread)
        asks = " To read one, use #{quoted(unread.asks)}." unless unread.asks.empty?
        unkept = " One that never changes as the game plays is not kept: test it in plain Ruby." if unread.unkept
        "The game has a local and an `@` name spelled so, and it cannot be told which you mean.#{asks}#{unkept}"
      end

      def other_keys_reason
        "It is a Hash with a key that is not a Symbol, a String or a whole number, and such a Hash is not read by " \
          "name. Read what is in it by its own name, or use `game.var`."
      end

      def quoted(asks) = asks.map { |ask| "`#{ask}`" }.join(" or ")

      def refuse!(trail, reason)
        raise Unreadable, "`#{Playthroughs.written_path(trail)}` cannot be read. #{reason}"
      end
    end
  end
end
