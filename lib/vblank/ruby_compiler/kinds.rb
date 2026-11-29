# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The kinds of value a played place holds, and the variable that holds each on the console.
    #
    # A place takes its kind from the first value it is given: a whole number is a number, a
    # fraction a fraction, true, false or a test is a flag (1 or 0), and a Symbol is a state, kept
    # as the number the game gave its name while building (State). A place given a value of another
    # kind later is a tagged value,
    # which the compiler does not build yet, so it is refused rather than answered otherwise than
    # Ruby.
    module Kinds
      # The most Symbols one game's states may name: a state is kept in a byte.
      MOST_STATE_NAMES = IR::KeptWidths.highest(:byte) + 1

      # A Symbol the game works out as it plays: a place of the state kind, read. Its handle holds
      # the number the game gave the name it holds (PerFrameVerbs#state_number), one numbering for
      # the whole game, so two places holding one name hold one number. To Ruby it is a Symbol and
      # never a number: `==` with a number is false while building, and `when Symbol` matches it.
      State = Data.define(:handle)

      # A value the game works out as it plays: a number, a test or a state (DSL::Value,
      # DSL::Condition, State).
      def self.played?(value) = value.is_a?(DSL::Value) || value.is_a?(DSL::Condition) || value.is_a?(State)

      # The kind of +value+ (:number, :fraction, :flag or :state), or nil for a value no place
      # holds yet. A fraction is a kind of its own: a place holding whole numbers cannot hold one.
      def self.of(value)
        case value
        when DSL::Condition, true, false then :flag
        when DSL::Value
          if value.boolean? then :flag
          elsif value.fraction? then :fraction
          else :number
          end
        when Integer then :number
        when Float then :fraction
        when Symbol, State then :state
        end
      end

      # An object per-frame code made (`Vec.new(x, y)`, `point.dup`, `reading.with(level: 2)`): an
      # object of a game's own class, held by the walk as its fields, never as a real Ruby object.
      #
      # ### Kept by value
      #
      # Most such objects are small values: a Struct, a Data or a class whose fields only
      # `initialize` sets. One of those is kept by value: it lives as its fields, each a known
      # value or a played one, and a place that holds it holds its fields (MadeVariable). That is
      # what Ruby means as long as nothing tells one object from an equal copy, so the walk refuses
      # what could: a change to one of its fields after it is made, and `equal?` or `object_id`
      # asked of it (Making). A played field is Order::Taken where the walk holds it, with
      # +settle+ the walk's own way to read it, so the object holds what its fields were when it
      # was made, however late the game reads them.
      #
      # ### Kept in variables
      #
      # A `once` made as the game plays that gives a new object keeps that one object, which the
      # game may change after (+placed+): its fields are variables, one set for the game, and a
      # change goes into them. Two names for it are one object, as in Ruby.
      #
      # An object of a making site whose objects change after they are made (Making) is kept the
      # same way, a set of variables for each time the walk meets the site: a slot of that site's
      # room, which the build can see.
      #
      # ### In a room of many slots
      #
      # An object of a class whose objects outlive the pass, or are made in a loop the game runs, is
      # a slot of its class's ObjectRoom (#in_room?): +room+, and +index+, the number of its slot,
      # which the game works out as it plays. Its fields are the room's lists at that number
      # (RoomField), and one that holds another object holds the number of its slot. Two names for it
      # are one object where they hold one number.
      class Made
        attr_reader :kind, :fields, :origin, :room, :index
        # +settle+ reads a field's value for the walk holding the object; +built_in+ is where the
        # build stood (the IR container) when its `initialize` began. +settle_index+ reads the
        # number of a slot of a room for the walk holding the object (Order#taken).
        attr_accessor :settle, :built_in, :settle_index

        # +kind+ is the object's class, +fields+ each field's value by name (a Struct's or Data's
        # member, `:x`, or an instance variable, `:@x`). +origin+ is the object this one is a copy
        # of, as the walk carries it. +sites+ are the making sites (Making::Site) that may have made
        # it: the one that did, or each that made an object a place holding this one was given.
        # None for a copy the walk carries, which asks its origin, and for the one object of a
        # `once`.
        def initialize(kind, fields, origin: nil, building: false, placed: false, made_here: false, sites: [].freeze)
          @kind = kind
          @fields = fields
          @origin = origin
          @sites = sites
          @building = building
          @placed = placed
          @made_here = made_here
          @escaped = false
          @settle = nil
          fields.each_value { |held| Made.escape_field_value!(held) }
        end

        # +held+, a field's value, is held by that field: a made object there is held by a place,
        # so a `once` may never keep it as its own one object (#fresh?) while this one keeps a copy.
        def self.escape_field_value!(held)
          held.escape! if held.is_a?(Made)
        end

        # Is the object being made: its `initialize` still being walked, which sets its fields?
        def building? = @building

        def built! = @building = false

        # Does the object keep its fields in variables (field name to Variable), as a `once` made
        # as the game plays keeps it?
        def placed? = @placed

        # Is the object kept by value, and made: neither kept in variables nor still being made?
        def value? = !@placed && !@building

        # Was the object made by the line that gave it, and is it held by no place: no copy of it
        # has been put anywhere? Such an object is held by nothing but the walk, so it may be
        # turned into one kept in variables (Making#placed_once_answer) with no other name left
        # holding a copy.
        def fresh?
          root = self
          root = root.origin while root.origin
          root.made_here? && !root.escaped?
        end

        def made_here? = @made_here

        # The making sites the object, or the one it was copied from, may have been made at.
        def sites = @origin ? @origin.sites : @sites

        # Is the object a slot of a making site's room: kept in variables, for one time the walk
        # met the site, rather than the one object of a `once`?
        def roomed? = @placed && !sites.empty? && !in_room?

        # Is the object a slot of its class's room of many slots (ObjectRoom)?
        def in_room? = !@room.nil?

        # The object in slot +index+ of +room+.
        def self.in_room(room, index)
          Made.new(room.kind, {}).tap { |made| made.put_in_room!(room, index) }
        end

        # The object kept in slot +index+ of +room+ from here on: each field the room's list at
        # that number.
        def put_in_room!(room, index)
          @room = room
          @index = index
          @placed = true
          @building = false
          @fields = room.field_kinds.to_h { |name, kind| [name, RoomField.new(room, name, kind, self)] }
        end

        # The same object, its slot's number held as +index+ (a value Order took): what another
        # walk holds.
        def with_index(index) = Made.in_room(@room, index)

        # The number of the object's slot, read now.
        def slot_number = @settle_index ? @settle_index.call(@index) : @index

        # The object kept in +variables+ (field name to Variable) from here on.
        def place_in!(variables)
          @fields = variables
          @placed = true
        end

        # The same object held again, with +fields+ in place of its own: a copy the walk carries.
        def copied(fields) = Made.new(@kind, fields, origin: self)

        # The object, or the one it was copied from, is held by a place now.
        def escape!
          @escaped = true
          @origin&.escape!
        end

        def escaped? = @escaped

        # What field +name+ holds, read now.
        def value_of(name)
          held = @fields.fetch(name)
          @settle && !@placed ? @settle.call(held) : held
        end

        # Is the object a Struct or a Data, whose `==` compares its members?
        def members? = (@kind <= Struct || @kind <= Data) || false
      end

      # A variable that holds one place's value on the console, of one kind.
      class Variable
        attr_reader :kind, :handle

        # +handle+ is the variable's DSL::Value; +kind+ what it holds (Kinds.of).
        def initialize(builder, handle, kind)
          @builder = builder
          @handle = handle
          @kind = kind
        end

        # A new variable named +name+ (or a free name like it), holding values of +value+'s kind,
        # set to +value+ where it is written.
        def self.made(builder, name, value, place)
          return ObjectReference.made(builder, name, value, place) if value.is_a?(Made) && value.in_room?
          return HeldObject.new(builder, value) if value.is_a?(Made) && value.roomed?
          return MadeVariable.made(builder, name, value, place) if value.is_a?(Made)

          # An object setup made, given to a local the game sets under a test: its class needs a
          # room, where the local holds the number of its slot.
          if MadeVariable.keepable?(value) && value.class.name && !builder.room_class?(value.class)
            raise Making::NeedsRoom.new(value.class, builder)
          end
          kind = Kinds.of(value) or refuse_unknown_kind!(value, place)
          name = builder.compiled_places.name_beside_setup(name)
          handle =
            case value
            when DSL::Value then builder.hidden_variable(:copy, like: value)
            when DSL::Condition then builder.var(builder.reserve_free_variable_name(name), false)
            when Symbol, State then state_variable(builder, name, 0, place)
            else builder.var(builder.reserve_free_variable_name(name), value)
            end
          new(builder, handle, kind).tap { |made| made.write(value, place) }
        end

        # The variable a place of setup holding +start+ is, starting from +start+ at power-on: the
        # variable itself where +start+ is a `var` handle. +within+ are the objects kept by value
        # that +start+ is in a field of.
        def self.started(builder, name, start, place, within: [])
          return new(builder, start, Kinds.of(start)) if start.is_a?(DSL::Value) && start.handle?
          if MadeVariable.keepable?(start)
            room = builder.object_room_holding(start, place)
            return ObjectReference.started(builder, name, start, room, place) if room

            return MadeVariable.started(builder, name, start, place, within: within)
          end

          kind = Kinds.of(start) or refuse_unknown_kind!(start, place)
          return new(builder, state_variable(builder, name, builder.state_number(start, place), place), kind) if kind == :state

          new(builder, builder.var(builder.reserve_free_variable_name(name), start), kind)
        end

        # A variable for a state, kept in a byte: it holds the number of a name, never more than
        # MOST_STATE_NAMES of them.
        def self.state_variable(builder, name, start, _place)
          builder.var(builder.reserve_free_variable_name(name), start, width: :byte)
        end

        # What a read of the place gives: a number's handle, a flag's test, a state's State.
        def read
          case @kind
          when :flag then DSL::Condition.new(@builder, IR::Build.binop(:!=, @handle.node, IR::Build.int(0)))
          when :state then State.new(handle: @handle)
          else @handle
          end
        end

        # +value+ written into the place, refused where it is of another kind.
        def write(value, place)
          MadeVariable.refuse_placed!(value, place) if value.is_a?(Made) && value.placed? && !value.in_room?
          refuse_other_kind!(value, place) unless Kinds.of(value) == @kind
          @builder.carry_nil_answer(value, @handle)
          case value
          when DSL::Condition
            @builder.consume_condition(value)
            @builder.store!(@handle.name, value.node)
          when true, false then @handle.store!(value ? 1 : 0)
          when Symbol then @handle.store!(@builder.state_number(value, place))
          when State then @handle.store!(value.handle)
          else @handle.store!(value)
          end
          self
        end

        def increase!(amount) = @handle.increase!(amount)
        def decrease!(amount) = @handle.decrease!(amount)

        def self.refuse_unknown_kind!(value, place)
          raise Refused.not_built_yet(place, "A place that holds #{class_words(value)} and that the game changes")
        end

        # The class of +value+ as the game wrote it, with its article: "an Integer", "a Vec".
        def self.class_words(value) = kind_words(class_written(value))

        # +kind+, a class, with its article.
        def self.kind_words(kind)
          shown = kind.name.to_s
          "#{shown.match?(/\A[AEIOU]/) ? 'an' : 'a'} #{shown}"
        end

        # The class of +value+ as the game wrote it: an Array or a Range holding values the game
        # works out, and a number or a Symbol the game works out, are the compiler's own while it
        # walks, never the class a refusal names.
        def self.class_written(value)
          case value
          when Walk::PlayedArray then Array
          when Walk::PlayedRange then Range
          when ArrayRoom then Array
          when DSL::Value then value.fraction? ? Float : Integer
          when State then Symbol
          when Made then value.kind
          else value.class
          end
        end

        private

        # How a refusal names each kind of value.
        KIND_WORDS = { number: "whole numbers", fraction: "a fraction", flag: "true or false", state: "a Symbol" }.freeze

        def refuse_other_kind!(value, place)
          given = KIND_WORDS.fetch(Kinds.of(value)) { Variable.class_words(value) }
          raise Refused.not_built_yet(place, "A place that holds #{KIND_WORDS.fetch(@kind)}, then is given #{given} (another kind),")
        end
      end

      # A field of an object in a room of many slots (Made#in_room?): the room's list for the field,
      # at the number of the object's slot. Read and written as a variable is.
      class RoomField
        attr_reader :kind

        def initialize(room, name, kind, owner)
          @room = room
          @name = name
          @kind = kind
          @owner = owner
        end

        # A field is no variable of its own, so no changing word of a variable stands for a write.
        def handle = nil

        def read = @room.read(@name, @owner.slot_number)

        def write(value, place)
          @room.write(@name, @owner.slot_number, value, place)
          self
        end
      end

      # A place that holds an object of a room of many slots (Made#in_room?): the number of its
      # slot, in a variable of its own. A place that lasts past the pass (+counted+) is one of the
      # object's holders, counted in the room as it is written (ObjectRoom#hold!); a local of the
      # pass is not, since it is gone when the pass ends.
      class ObjectReference < Variable
        attr_reader :room

        # A local of the pass, or a test's answer, holding +made+.
        def self.made(builder, name, made, place)
          new(builder, name, made.room, counted: false).tap { |reference| reference.write(made, place) }
        end

        # A place setup left holding +start+, an object setup made, whose class has +room+: the
        # slot +start+ holds from power-on (ObjectRoom#counted_start_slot).
        def self.started(builder, name, start, room, place)
          new(builder, name, room, counted: true, start: room.counted_start_slot(start, place))
        end

        def initialize(builder, name, room, counted:, start: 0)
          super(builder, builder.var(builder.reserve_free_variable_name(name), start), :object)
          @room = room
          @counted = counted
        end

        def read = Made.in_room(@room, @handle)

        # +value+, an object of the same room, written: its slot held one more time, and the slot
        # the place held let go of, where the place is counted.
        def write(value, place)
          # An object setup made has a slot of its own from power-on.
          value = Made.in_room(@room, @room.held_start_slot(value, place)) if value.instance_of?(@room.kind) && MadeVariable.keepable?(value)
          unless value.is_a?(Made) && value.in_room? && value.room.equal?(@room)
            raise Refused.not_built_yet(place, "A place that holds #{@room.kind_words} made as the game plays, then is given " \
                                               "#{Variable.class_words(value)},")
          end

          slot = value.slot_number
          if @counted
            # Read more than once: a number worked out (a field of another object) is kept first.
            slot = @room.stepped(:number, slot)
            @room.hold!(slot)
            @room.let_go!(@handle)
          end
          @handle.store!(slot)
          self
        end

        def increase!(_amount) = raise(IR::InvariantError, "an object has no number to increase")
        def decrease!(_amount) = raise(IR::InvariantError, "an object has no number to decrease")
      end

      # A local of the pass, or a test's answer, that holds one slot of a making site's room
      # (Made#roomed?): a name for that one object. Given another object, it would be a choice
      # between two, which is not built yet.
      class HeldObject < Variable
        attr_reader :object

        def initialize(builder, object)
          super(builder, nil, :object)
          @object = object
        end

        def read = @object

        def write(value, place)
          return self if value.equal?(@object)
          raise Making::NeedsRoom.new(@object.kind, @builder) if value.is_a?(Made) && value.kind.equal?(@object.kind)

          raise Refused.not_built_yet(place, "A place that holds #{Variable.kind_words(@object.kind)} made as the game plays, " \
                                             "then is given #{Variable.class_words(value)} as well,")
        end

        def increase!(_amount) = raise(IR::InvariantError, "an object has no number to increase")
        def decrease!(_amount) = raise(IR::InvariantError, "an object has no number to decrease")
      end

      # A place that holds an object kept by value (Made): a variable for each of its fields.
      class MadeVariable < Variable
        # The kinds of value no object kept by value is: Ruby's own, and what VBlank hands a game.
        UNKEPT_CLASSES = [Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Array, Hash, Range, Module, Proc,
                          Method, DSL::Value, DSL::Condition, State, Made].freeze

        attr_reader :made_kind, :fields

        # +sites+ are the making sites of the objects the place may hold now (Made#sites).
        def initialize(builder, made_kind, fields, sites = [])
          super(builder, nil, :object)
          @made_kind = made_kind
          @fields = fields
          @sites = sites.dup
          @made_in = builder.statement_mark.container
        end

        # A new place holding +made+, each field a variable of its own named after +name+.
        def self.made(builder, name, made, place)
          refuse_placed!(made, place, builder) if made.placed?
          refuse_building!(made, place) if made.building?
          made.escape!
          fields = made.fields.keys.to_h do |field|
            [field, Variable.made(builder, field_label(name, field), made.value_of(field), place)]
          end
          new(builder, made.kind, fields, made.sites)
        end

        # The place setup left holding +start+, an object setup made (#keepable?), each field
        # starting from what setup left in it: an object setup left in one is a place of its own
        # there. One that holds itself, at any depth, has no end to keep by value, so it needs a room.
        def self.started(builder, name, start, place, within: [])
          raise Making::NeedsRoom.new(start.class, builder) if within.any? { |outer| outer.equal?(start) }

          fields = fields_of(start).to_h do |field, value|
            if value.is_a?(DSL::Value)
              raise Refused.not_built_yet(place, "A place the game changes that starts as #{Variable.kind_words(start.class)} holding #{Variable.class_words(value)}")
            end

            [field, Variable.started(builder, field_label(name, field), value, place, within: [*within, start])]
          end
          new(builder, start.class, fields)
        end

        # Is +start+ an object setup made whose place may keep it by value: one of a game's own
        # classes, with no methods of its own beside its class's.
        def self.keepable?(start)
          return false if UNKEPT_CLASSES.any? { |kind| start.is_a?(kind) } || start.class.name.to_s.start_with?("VBlank::")

          start.singleton_methods.empty?
        end

        # Each field of +object+, a real object setup made, and what it holds.
        def self.fields_of(object)
          names = object.is_a?(Struct) || object.is_a?(Data) ? object.class.members : object.instance_variables
          names.to_h { |field| [field, Places.field_start(object, field)] }
        end

        def self.refuse_building!(made, place)
          raise Refused.not_built_yet(place, "#{Variable.kind_words(made.kind).sub(/\Aa/, "A")} kept in a place while its `initialize` runs")
        end

        def self.field_label(name, field) = :"#{name}_#{field.to_s.delete('@')}"

        # +made+, an object kept in variables, given to a place that keeps its objects by value. An
        # object of a room the build can see needs a room of many slots, which the build starts
        # again to make (Making::NeedsRoom).
        def self.refuse_placed!(made, place, builder = nil)
          kind = Variable.kind_words(made.kind).sub(/\Aa/, "A")
          raise Making::NeedsRoom.new(made.kind, builder) if made.roomed? && builder
          if made.roomed?
            raise Refused.not_built_yet(place, "#{kind} made as the game plays and changed after it is made, " \
                                               "kept in a place that lasts past the pass, a local set under a test, or an object kept by value,")
          end

          raise Refused.not_built_yet(place, "#{kind} that a `once` makes as the game plays, kept in a second place,")
        end

        # What a read of the place gives: the object, its fields read from their variables.
        def read = Made.new(@made_kind, @fields.transform_values(&:read), sites: @sites.dup.freeze)

        # +value+, an object kept by value of the place's class, written field by field.
        def write(value, place)
          MadeVariable.refuse_placed!(value, place, @builder) if value.is_a?(Made) && value.placed? && value.kind.equal?(@made_kind)
          MadeVariable.refuse_placed!(value, place) if value.is_a?(Made) && value.placed?
          # Another object setup made, which another name may change: the class needs a room.
          raise Making::NeedsRoom.new(@made_kind, @builder) if value.instance_of?(@made_kind) && MadeVariable.keepable?(value) && @made_kind.name
          unless value.is_a?(Made) && value.kind.equal?(@made_kind) && value.fields.keys == @fields.keys
            raise Refused.not_built_yet(place, "A place that holds #{Variable.kind_words(@made_kind)} made as the game plays, then is given #{written(value)},")
          end
          MadeVariable.refuse_building!(value, place) if value.building?

          value.escape!
          note_sites(value.sites)
          @fields.each { |field, variable| variable.write(value.value_of(field), place) }
          self
        end

        def increase!(_amount) = raise(IR::InvariantError, "an object has no number to increase")
        def decrease!(_amount) = raise(IR::InvariantError, "an object has no number to decrease")

        private

        # +sites+, those of an object written into the place now. A write where the place was
        # made, outside any test or loop the game makes since, runs on every path that reaches the
        # place, so the place holds that object alone after it; a write under one may be skipped,
        # so the place may hold what it held before too.
        def note_sites(sites)
          @sites = @builder.statement_mark.container.equal?(@made_in) ? sites.dup : @sites | sites
        end

        def written(value)
          return "#{Variable.class_words(value)} with other fields" if value.is_a?(Made) && value.kind.equal?(@made_kind)
          return "#{Variable.class_words(value)} that setup made" if MadeVariable.keepable?(value)

          Variable.class_words(value)
        end
      end
    end
  end
end
