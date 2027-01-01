# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The room of many slots that the objects of one class live in, where the game keeps them in a
    # place that lasts past the pass, or makes them in a loop it runs or a verb's block. Ruby makes
    # such an object on the heap and frees it once nothing holds it. A console has no heap, so the
    # room is set aside before the game starts: a list for each field, a slot of each list for each
    # object, and the object is the number of its slot (Kinds::Made#in_room?). A field that holds
    # another such object holds the number of its slot in its own class's room.
    #
    # ### When a slot is free
    #
    # A place that lasts past the pass (a local or a field of setup's, Kinds::ObjectReference) is a
    # holder, counted in the room's holders list as the game writes the place, and so is a field of
    # an object in a room (#write). A local of the pass
    # is not counted, since it is gone when the pass ends, and Ruby may still read the object
    # through it until then. So a slot is free when nothing counted holds it and it was neither made
    # nor let go of in this pass: the made-on list keeps the number of the pass each slot was last
    # made or let go of in, and the room's pass number goes up by one at the top of every pass of
    # the game loop. A slot let go of in this pass may still be held by a local, so it waits for the
    # next pass.
    #
    # An object setup made that a place holds when the game starts has a slot of its own, set up
    # before the game starts (#pinned_slot). Each place the game counts that starts holding it is a
    # holder from power-on (#counted_start_slot), so its slot is freed as any is once they let go.
    # A name the game never changes that the walk reads it through is not counted, so where the
    # walk meets one, the slot is held for the whole game (#held_start_slot).
    #
    # Making an object when no slot is free stops the game, naming the line and the setting that
    # gives the class more room.
    #
    # ### What a freed object held
    #
    # An object whose slot is free may still hold others in its fields, and each is let go of when
    # the slot is taken again (#let_go_of_fields!). Nothing can read them before that: nothing held
    # the object in the pass it was taken in, so no local of the pass can have come by one through
    # it. So a chain of any length is let go of a link at a time, as the game makes objects, and
    # never in one long walk. A room found full first has every free slot of the rooms whose
    # objects can hold its own let go of what it still holds (FullRoom), so it is never full of
    # objects only freed ones hold.
    #
    # Objects that hold each other in a loop keep their slots for ever, as Ruby's would not
    # (decision E). Where a loop holds slots of a full room, the stop names it, and looking for one
    # costs nothing until then (FullRoom).
    #
    # ### A field that may be nil
    #
    # A field may hold nil beside values of its one kind, as any place may (Kinds::OrNil): an object's
    # is the number of no slot, a Symbol's and a flag's a number of its own, and a number's is in a
    # list beside it, 1 where the slot's field is nil. Which fields may, and the kind of one that holds
    # nil first, are known from one build to the next by the class and the field (#field_site). A
    # field given nil lets go of the object it held as one given another object does.
    #
    # ### What a slot costs
    #
    # Each field read or written is a list read or write at the slot's number. Making an object
    # looks through the slots for a free one, one test of two list reads a slot until it finds
    # one, and a write into a counted place is two list changes beside the store.
    #
    # Method: a pool of slots for each class with reference counts, rings freed by trial deletion,
    # as Nim's memory management does.
    class ObjectRoom
      # How many objects of a class the game may keep at once where it does not say
      # (Settings#rooms).
      DEFAULT_SLOTS = 8

      # The holders a slot setup's object starts in is given: more than any game counts down, so
      # the slot is never free.
      PINNED_HOLDERS = 1 << 30

      # A field of a room an earlier build made, for #initialize: its +kind+, or the name of the class
      # of what it holds.
      FieldOfKind = Data.define(:kind)

      # How wide each kind of field's list is. An object's is the number of a slot.
      WIDTHS = { number: :word, fraction: :word, flag: :byte, state: :byte, object: :word, choice: :word, words: :byte }.freeze

      # The pass a slot was last made or let go of in, where nothing it holds is left to let go of:
      # one never taken, and one FullRoom has been through.
      PASS_HOLDING_NOTHING = -1

      attr_reader :kind, :capacity, :field_kinds

      # Each field that holds an object of one class, and the class.
      attr_reader :held_kinds

      # The room's lists of holders, and of the pass each slot was last made or let go of in.
      attr_reader :holders, :made_on

# The room size from which a search for a free slot starts where the last one ended. A bigger room is searched
# every time an object is made, and a lone search from slot 0 passes every slot held below the free one, which
# is most of the room where objects are let go of about as they were made (a shower, a queue of bullets).
      SEARCH_FROM_CURSOR_AT = 16

# A stop where every slot is held: the branch it is in, the variable the search for a slot
      # set, and the line that makes the object.
      FullStop = Data.define(:body, :found, :place)

      # The line that first needed the room.
      attr_reader :made_at

      # A room for +kind+ holding +capacity+ objects, whose fields are those of +samples+ (name to
      # a value of the field's kind), set aside before the game starts. +pass+ is the game's pass
      # number (PerFrameVerbs#room_pass_number). +place+ is the line that needed it.
      def initialize(builder, kind, capacity, samples, pass, place, setup_objects: nil, sized: true)
        Refused.own_identity!(kind, place) if Kinds.own_identity?(kind)
        named = DSL::GameVariables.chosen_names_of(kind).keys.first
        # Its objects' fields are items of lists, which have no names of their own.
        raise Refused.not_built_yet(place, "A name that `game_variables` gives `#{named}` of #{Kinds::Variable.kind_words(kind)} made as the game plays") if named

        @builder = builder
        @kind = kind
        @made_at = place
        @capacity = capacity
        @pass = pass
        @cursor = capacity >= SEARCH_FROM_CURSOR_AT ? builder.room_cursor_variable(ObjectRoom.list_base(kind), room_words) : nil
        @held_kinds = {}
        @full_stops = []
        @full_words = Set[]
        @proven_big_enough = false
        @field_kinds = samples.transform_values { nil }
        samples.each { |name, sample| note_field_start(name, sample, place) }
        note_learnt_fractions
        @pinned = {}.compare_by_identity
        @made_by_setup = {}.compare_by_identity
        @setup_objects = setup_objects
        @sized = sized
        @makes_objects = false
        @pinned_at = {}.compare_by_identity
        @unheld = {}
        @made_on_sets = {}
        @starting_holders = {}
        @counted_starts = {}
        @held_for_good = {}
        @held_by = []
        base = ObjectRoom.list_base(kind)
        @lists = {}
        @absent_lists = {}
        @tags = {}
        @slot_lists = {}
        @field_kinds.each_key { |name| declare_field(name) }
        builder.record_at_boot do
          @holders = builder.declare_list(:"#{base}_holders", capacity: capacity, full_of: 0)
          @made_on = builder.declare_list(:"#{base}_made_on", capacity: capacity, full_of: PASS_HOLDING_NOTHING)
        end
        note_room_lists(@holders, @made_on)
      end

      # The start of the room's lists' names: `roomed_ball_room` for RoomedBall.
      def self.list_base(kind)
        :"#{RubyCompiler.snake_case(RubyCompiler.class_name(kind).gsub('::', '_'))}_room"
      end

      # The bytes of memory the room's lists take: a slot of each field's list, the holders' and
      # the made-on list's, for each object.
      def memory_bytes
        widths = @field_kinds.sum { |name, field| field ? IR::KeptWidths::BYTES.fetch(width_of_field(name, field), 4) : 0 }
        @capacity * (widths + @absent_lists.size + @tags.size + (4 * @slot_lists.values.sum(&:size)) + 8)
      end

      # The lists a save record keeps for the room: each field's, the lists that say which fields
      # are nil, and the holders and made-on lists. Nil where a field holds an object, which a list
      # of numbers does not keep. A cursor a search starts from is not kept: wherever it stands, the
      # search goes round to every slot.
      def saved_lists
        return nil if holds_objects?

        [*@lists.values, *@absent_lists.values, *@tags.values, *@slot_lists.values.flatten, @holders, @made_on]
      end

      # The name of the variable a search of the room starts from, or nil where it keeps none.
      def cursor_name = @cursor&.name

      # The names of the room's lists.
      def list_names
        [*@lists.values, *@absent_lists.values, *@tags.values, *@slot_lists.values.flatten, @holders, @made_on].map(&:name)
      end

      # Does a line of the game make an object in the room as it plays?
      def makes_objects? = @makes_objects

      # How many slots the objects setup made took.
      def pinned_count = @pinned.size

      # The names of the lists one field is kept in: its +values+, the one that says which slots
      # hold nil, the byte beside each that says its kind, and those of the numbers of its words.
      # Each is nil, or +slots+ empty, where the field has none.
      FieldListNames = Data.define(:values, :is_nil, :kinds, :slots)

      # The lists field +name+ is kept in, for a test that reads it by name (KeptNames).
      def field_list_names(name)
        FieldListNames.new(values: @lists[name]&.name, is_nil: @absent_lists[name]&.name, kinds: @tags[name]&.name,
                           slots: (@slot_lists[name] || []).map(&:name))
      end

      # Was a slot of the room ever given to a holder that outlasts the pass?
      def held? = !@held_by.empty?

      # Does every holder a slot was ever given to have only names that the block answers true for?
      # One with no name, a name of setup's that the game never changes, never does.
      def held_only_by?
        @held_by.all? do |by|
          names = by.call
          !names.empty? && names.all? { |name| name && yield(name) }
        end
      end

      # Each field, with its kind, or the name of the class of what it holds (FieldOfKind).
      def learnt_fields
        @field_kinds.map do |name, kind|
          # One of several objects is known of by its place (Choices), and is no kind until it is.
          [name, kind == :choice ? nil : (@held_kinds.key?(name) ? @held_kinds.fetch(name).name : kind)].freeze
        end.freeze
      end

      # Is +name+ one of the room's lists?
      def list?(name) = [*@lists.values, *@absent_lists.values, *@tags.values, *@slot_lists.values.flatten, @holders, @made_on].any? { |list| list.name == name }

      # The class with its article, as a message names it.
      def kind_words = Kinds::Variable.kind_words(@kind)

      # Does +fields+ (name to value) hold the fields this room's objects have?
      def fits?(fields) = fields.keys == @field_kinds.keys

      # Can an object of the room hold another in a field?
      def holds_objects? = held_rooms_by_field.any?

      # The rooms of what each field that holds objects of rooms may hold: one where it holds one class, more where it
      # holds one of several objects (Choices).
      def held_rooms_by_field
        @field_kinds.keys.to_h { |name| [name, held_rooms(name)] }.reject { |_, rooms| rooms.empty? }
      end

      def held_rooms(name)
        case @field_kinds.fetch(name)
        when :object then [held_room(name)]
        when :choice then members(name).filter_map(&:room)
        else []
        end
      end

      # The room of +name+'s object in the slot at +at+, and the number of its slot there, handed to the block on
      # the path where it is one of that room's. What the field holds is kept in a variable first, but where the
      # block +reads_once+ what it holds.
      def each_held_slot(name, at, reads_once: false, &)
        several = @field_kinds.fetch(name) == :choice
        if reads_once && !several
          (@lists.fetch(name)[at] >= 0).open_branch if or_nil?(name)
          yield held_room(name), @lists.fetch(name)[at]
          return or_nil?(name) && @builder.close_branch
        end

        held = @builder.object_step_variable(:held)
        held.write_value(@lists.fetch(name)[at])
        return @builder.choices.each_room_slot(held, members(name), may_be_nil: or_nil?(name), &) if several

        branch_if_slot(held, or_nil?(name)) { yield held_room(name), held }
      end

      # A slot no object holds, taken for one made at +place+: its number, a variable the game
      # sets here. The game stops here where every slot is held.
      def take_slot!(place)
        @makes_objects = true
        found = @builder.hidden_variable(:copy)
        search(found)
        full = found < 0
        full.open_branch
        @full_stops << FullStop.new(body: @builder.statement_mark.container, found: found, place: place)
        record_full_stop(place)
        @builder.close_branch
        let_go_of_freed_fields!(found) if holds_objects?
        @made_on[found] = @pass
        @unheld[found.name] = @builder.statement_mark.container
        @made_on_sets[found.name] = @builder.statement_mark.last unless holds_objects?
        found
      end

      # +found+ set to a slot no object holds, or to less than nought where every one is held.
      #
      # A big room starts at the slot after the last one found, and goes round the end of the room to where it began, so a
      # slot freed in about the order it was taken is found at once. Any free slot is the right answer: no line of the
      # game can tell which of them it got.
      def search(found)
        found.write_value(-1)
        return search_from_first(found) unless @cursor

        at = @builder.hidden_variable(:copy)
        @builder.repeat(@capacity, stop_when: found >= 0) do |turn|
          at.write_value(@cursor + turn)
          (at >= @capacity).open_branch
          at.write_value(at - @capacity)
          @builder.close_branch
          free = (@holders[at] == 0) & (@made_on[at] != @pass)
          free.open_branch
          found.write_value(at)
          @builder.close_branch
        end
        (found >= 0).open_branch
        @cursor.write_value(found + 1)
        @builder.close_branch
      end

      def search_from_first(found)
        @builder.repeat(@capacity, stop_when: found >= 0) do |at|
          free = (@holders[at] == 0) & (@made_on[at] != @pass)
          free.open_branch
          found.write_value(at)
          @builder.close_branch
        end
      end

      # Is slot +at+ free, and does what it held wait to be let go of? A test the game makes.
      def freed_and_holding(at) = (@holders[at] == 0) & (@made_on[at] != @pass) & (@made_on[at] > PASS_HOLDING_NOTHING)

      # Was slot +at+ made, or let go of, in this pass? A test the game makes.
      def made_or_freed_in_pass(at) = @made_on[at] == @pass

      # Each field of the object in slot +at+ lets go of what it holds. No local of the pass can read
      # what it held (the class comment), so a slot that nothing else holds is free at once.
      def let_go_of_fields!(at)
        held_rooms_by_field.each_key do |name|
          each_held_slot(name, at) { |room, slot| room.holders[slot] = room.holders[slot] - 1 }
        end
      end

      # May the field +name+ hold nil, beside one kind of value? A field that holds nil beside
      # true or false and a whole number keeps nil as a value of its byte instead (#mixed_nil?).
      def or_nil?(name) = @builder.or_nil?(field_site(name)) && !mixed_nil?(name)

      # May the field +name+ hold nil beside true or false and a whole number (a nilable Mixed)?
      def mixed_nil?(name) = @builder.mixed_nil?(field_site(name))

      # May the field +name+ hold true or false at one time and a whole number at another (Kinds::Mixed)?
      # So is a field that holds a String beside them (#mixed_words?).
      def mixed?(name) = @builder.mixed?(field_site(name)) || mixed_words?(name) || mixed_symbol?(name) || mixed_fraction?(name)

      # May the field +name+ hold a fraction beside true or false or a whole number, each kept as
      # given? Its number is the fraction's raw number then, and the byte beside it is FRACTION. A
      # field that holds whole numbers and was given a fraction holds fractions only
      # (#note_learnt_fractions), until a line asks what kind its numbers are.
      def mixed_fraction?(name) = @builder.mixed_fraction?(field_site(name)) || @builder.field_kind_matters?(RubyCompiler.class_name(@kind), name)

      # May the field +name+ hold a Symbol beside true or false or a whole number? Its number is
      # the Symbol's number then, and the byte beside it is SYMBOL.
      def mixed_symbol?(name) = @builder.mixed_symbol?(field_site(name))

      # May the field +name+ hold a String beside true or false or a whole number? Its number is the
      # String's number in the game's table then, and the byte beside it is WORDS.
      def mixed_words?(name) = @builder.mixed_words?(field_site(name))

      # What the field +name+ is known by from one build of the game to the next (Places::OrNilPlace).
      def field_site(name) = [:room_field, RubyCompiler.class_name(@kind), name].freeze

      # Runs the block where +slot+ is a slot: on every path, unless it +may_be_nil+, the number of none.
      def branch_if_slot(slot, may_be_nil)
        return yield unless may_be_nil

        (slot >= 0).open_branch
        begin
          yield
        ensure
          @builder.close_branch
        end
      end

      # The room of what the field +name+ holds.
      def held_room(name) = @builder.object_room_of(@held_kinds.fetch(name))

      # The stop where every slot is held: what happened, why it can, and the setting that gives
      # the class more room. +loop_words+ name a loop of objects that holds slots of it (FullRoom).
      def full_message(place, loop_words = nil)
        "#{place}: The room for #{@kind.name} objects is full. It holds #{@capacity} of them, and this line makes one " \
          "more. #{"#{loop_words} " if loop_words}An object keeps its place in the room while a variable or a field holds it. " \
          "An object made or let go of in a pass also keeps its place until the pass ends, because a local of the pass can still use it. An object " \
          "that setup made keeps its place for all of the game if a name that the game does not change holds it. To fix " \
          "this, give the class a bigger room: `rooms: { #{@kind.name} => #{@capacity * 2} }` on `VBlank.game`. Or keep " \
          "fewer of them at once."
      end

      # The game stops with #full_message here.
      def record_full_stop(place, loop_words = nil)
        words = full_message(place, loop_words)
        @full_words << words
        @builder.record_stop(words)
      end

      # The build proved that the game can never take more places than the room has (RoomBound).
      def note_proven_big_enough! = @proven_big_enough = true

      def proven_big_enough? = @proven_big_enough

      # Are +words+ those of one of the room's stops?
      def full_stop_message?(words) = @full_words.include?(words)

      # The stops where the room is full recorded since this was last asked, each once.
      def remove_full_stops! = @full_stops.shift(@full_stops.size)

      # The slot +start+, an object setup made, holds from power-on, one more of whose holders is a
      # place the game counts (Kinds::ObjectReference.started): it lets go of the slot when the game
      # gives it another object.
      #
      # +by+ gives the names of the variables and lists that are the holder, asked once the build
      # has made them all: every way to give out a slot says who holds it (#held_only_by?).
      def counted_start_slot(start, place, by:)
        @held_by << by
        slot = pinned_slot(start, place)
        @counted_starts[slot] += 1
        set_starting_holders(slot)
        slot
      end

      # The slot +start+, an object setup made, holds from power-on, which a name the game never
      # changes reaches (a local or a field of setup's, a constant): no count knows when that name
      # lets go, so the slot stays held for the whole game.
      def held_start_slot(start, place)
        @held_by << -> { [nil] }
        slot = pinned_slot(start, place)
        @held_for_good[slot] = true
        set_starting_holders(slot)
        slot
      end

      # +objects+, the items of an Array that setup made, are added to those setup made so far, each
      # counted once however many Arrays hold it, so a refusal for a room too small says how many
      # the room must hold, not only the one it ran out at.
      def note_made_by_setup(objects) = objects.each { |object| @made_by_setup[object] = true }

      # The slot +start+, an object setup made, holds from power-on: its fields set before the game
      # starts. The same slot for every name that reaches it.
      def pinned_slot(start, place)
        @pinned.fetch(start) do
          if @pinned.size >= @capacity
            note_made_by_setup(@setup_objects.call) if @setup_objects
            @setup_objects = nil
            made = [@made_by_setup.size, @pinned.size + 1].max
            name = @kind.name
            # A room the game did not size is made bigger in the next build.
            @builder.compiled_places.note_found(Places::RoomTooSmallKey.new(kind_name: name, count: made)) unless @sized
            what = "#{made} #{name} objects that setup made, more than the #{@capacity} its room holds,"
            raise Refused.at(place, what,
                             why: "Each #{name} that setup made and the game reaches keeps a place in " \
                                  "the room for all of the game.",
                             fix: "To fix this, give the class a bigger room: " \
                                  "`rooms: { #{name} => #{made} }` on `VBlank.game`.")
          end

          slot = @pinned.size
          fields = Kinds::MadeVariable.fields_of(start)
          refuse_other_fields!(place) unless fits?(fields)
          @counted_starts[slot] = 0
          @pinned_at[start] = place
          @pinned[start] = slot # before its fields: an object can hold itself
          @builder.record_at_boot do
            @starting_holders[slot] = IR::Build.list_set(@holders.name, IR::Build.int(slot), IR::Build.int(0))
            @builder.record_statement(@starting_holders[slot])
            @made_on[slot] = 0 if holds_objects?
          end
          set_starting_fields(slot, fields, place)
          slot
        end
      end

      # +fields+ of the object setup made in slot +slot+, set before the game starts. One that holds an
      # object is one of its holders from power-on, and what it holds has a slot of its own.
      def set_starting_fields(slot, fields, place)
        fields = fields.to_h do |name, value|
          accept_value(name, value, place)
          [name, object_field?(name) ? starting_number(name, value, place) : value]
        end
        @builder.record_at_boot do
          fields.each { |name, value| object_field?(name) ? @lists.fetch(name)[slot] = value : write(name, slot, value, place) }
        end
      end
      private :set_starting_fields

      # The slot of +value+, an object setup left in the field +name+ of another, or nil.
      def starting_number(name, value, place)
        return Kinds::OrNil::NIL_SLOT if value.nil?

        if @field_kinds.fetch(name) == :choice
          refuse_other_object!(name, value, place) unless Kinds::MadeVariable.keepable?(value) || Kinds.read_only_handle?(value)
          @builder.choices.note_given(field_site(name), value, place)
          room = @builder.object_room_holding(value, place)
          value = Kinds::Made.in_room(room, room.counted_start_slot(value, place, by: field_holder(name))) if room
          return @builder.choices.number_of(value)
        end
        return note_choice(name, value, place) || Kinds::OrNil::NIL_SLOT if another_class?(name, value)

        refuse_other_object!(name, value, place) unless value.instance_of?(@held_kinds.fetch(name))
        @builder.object_room_holding(value, place).counted_start_slot(value, place, by: field_holder(name))
      end
      private :starting_number

      # Who holds what the field +name+ holds: the list the field is kept in.
      def field_holder(name) = -> { [@lists.fetch(name).name] }
      private :field_holder

      def object_field?(name) = %i[object choice].include?(@field_kinds.fetch(name))
      private :object_field?

      # The slot +object+, an object setup made, holds here, or nil where it has none.
      def pinned_number(object) = @pinned[object]

      # Does the field +name+ hold an object of the class named +kind_name+, or nil, and no other?
      def holds_only?(name, kind_name) = @field_kinds[name] == :object && @held_kinds[name] && RubyCompiler.class_name(@held_kinds[name]) == kind_name

      # For a test that reads by name an object setup made, in slot +slot+ (KeptNames): nil where
      # a name holds it there for the whole game, else the list that keeps the pass each slot was
      # last let go of or taken in, which is above 0 once either happens to it.
      def setup_slot_stamp_list(slot) = (@made_on.name unless @held_for_good[slot])

      # Each object setup made that has a slot of its own here, and the line that first held it.
      def pinned_objects = @pinned.keys.map { |object| [object, @pinned_at.fetch(object)] }

      # The holders slot +slot+ of an object setup made starts the game with: each counted place
      # that starts holding it, or more than any game counts down where a name the game never
      # changes holds it. Set in the statement put before the game starts, which a place met later
      # in the build changes.
      def set_starting_holders(slot)
        count = @held_for_good[slot] ? PINNED_HOLDERS : @counted_starts[slot]
        @starting_holders.fetch(slot).set_operand(:value, IR::Build.int(count))
      end
      private :set_starting_holders

      # The list field +name+ is kept in, indexed by slot, when it holds plain numbers (not nil, a
      # fraction or another object); nil otherwise. A sort by that field can be the list sort.
      def number_field_list(name)
        @lists[name] if @field_kinds[name] == :number && !or_nil?(name) && !mixed?(name)
      end

      # What field +name+ of the object in slot +slot+ holds, read now: nil for one that no line met so far
      # gives anything else.
      def read(name, slot)
        read_unmarked(name, slot).tap { |read| @builder.mark_promoted(read, sources_of(name)) }
      end

      private def read_unmarked(name, slot)
        kind = @field_kinds.fetch(name) or return nil
        item = @lists.fetch(name)[slot]
        @builder.nil_answers.note_list_read(item, @lists.fetch(name).name) if %i[number fraction object].include?(kind)
        # A field read and not used is one Ruby reads for nothing too.
        item.discard! if object_field?(name) || or_nil?(name)
        return choice_read(name, item) if kind == :choice
        return or_nil_read(name, kind, item, slot) if or_nil?(name)
        # The build that finds the field holds a String beside a number, which is thrown away, has
        # no byte beside it yet and reads the field as the kind it began as.
        return mixed_read(name, item, slot) if mixed?(name) && @tags.key?(name)

        case kind
        when :flag then DSL::Condition.new(@builder, IR::Build.binop(:!=, item.node, IR::Build.int(0)))
        when :state then Kinds::State.new(handle: item)
        when :words then Kinds::Words.new(handle: item, strings: words_of(name).dup.freeze, source: FieldWords.new(self, name), slots: slot_reads(name, slot))
        when :object then Kinds::Made.in_room(held_room(name), item).tap { |made| made.source = field_site(name) }
        else item
        end
      end

      # +value+ written into field +name+ of the object in slot +slot+, refused where it is of
      # another kind. The object is +new+ where the line that makes it writes it: what the slot's
      # field holds is what another object left in it.
      def write(name, slot, value, place, new: false)
        @builder.note_feeds(field_site(name), value) if @builder.marked_any?
        value = Kinds::Mixed.of_or_nil(@builder, value) if Kinds::Mixed.beside_nil?(value) && mixes_beside_nil?(name, value)
        accept_value(name, value, place)
        field = @field_kinds.fetch(name) or return
        return write_choice(name, slot, value, place, new: new) if field == :choice
        return note_choice(name, value, place) if field == :object && another_class?(name, value)
        return write_object(name, slot, value, place, new: new) if field == :object

        refuse_other_object!(name, value, place) if value.is_a?(Kinds::Made) || Kinds::MadeVariable.keepable?(value)
        return note_mixed_words_given(name) if field == :words && !value.nil? && Kinds::Variable.mixable?(value)
        return write_mixed_words(name, slot, value, place) if mixing_words?(name, field, value)
        return note_mixed_symbol_given(name) if field == :state && !value.nil? && Kinds::Variable.mixable?(value)
        return write_mixed_symbol(name, slot, value, place) if mixing_symbol?(field, value)
        return write_words(name, slot, value, place) if field == :words
        return write_mixed_nil(name, slot, place) if value.nil? && mixed?(name)
        return write_mixed_fraction(name, slot, value, place) if field == :number && mixed_fraction?(name) && Kinds::Variable.fraction_value?(value)
        return note_mixed_fraction_given(name, place) if value.is_a?(Kinds::Mixed) && value.fraction? && field == :number && !mixed_fraction?(name)
        note_nil_beside_two_kinds(name, field, value)
        return write_mixed(name, slot, value, place) if mixing?(name, field, value)

        given = value.is_a?(Kinds::OrNil) ? value.kind : Kinds.of(value)
        return note_fraction_field(name, place) if field == :number && given == :fraction
        if field == :fraction && given == :number && !value.is_a?(Kinds::OrNil)
          # Whole numbers given to a field of fractions are fractions from then on, as a field given
          # a fraction after whole numbers is: a line that asks what kind they are makes the field
          # keep each as given.
          note_fraction_field(name, place)
          value = fraction_of(value)
          given = :fraction
        end
        unless value.nil? || given == field
          raise Refused.not_built_yet(place, "A field of #{kind_words} that holds #{Kinds::Variable::KIND_WORDS.fetch(field)}, then " \
                                             "is given #{Kinds::Variable::KIND_WORDS.fetch(given) { Kinds::Variable.class_words(value) }} (another kind),")
        end

        @builder.nil_answers.note_asked(@lists.fetch(name).name) if or_nil?(name)
        @absent_lists[name]&.then { |absent| absent[slot] = absent_number(value) }
        write_number(@lists.fetch(name), field, slot, value, place)
      end

      # +number+, the number of a slot read more than once in one step, kept in a variable where it is
      # worked out.
      def stepped(role, number)
        return number unless number.is_a?(DSL::Value) && !number.handle?

        @builder.object_step_variable(role).tap { |kept| kept.write_value(number) }
      end

      # The object in slot +slot+ is held by one more place that lasts past the pass.
      # A slot found free holds nothing, so the first place given its object, in the lines that run
      # once each time it is made (no test or loop the game makes since), sets its holders to one
      # rather than adding one. A slot given by another name (a local a test may change) could be
      # any of them, so after it each may be held already.
      # +by+ gives the holder's names, as #counted_start_slot takes them.
      def hold!(slot, by:)
        @held_by << by
        known = slot.is_a?(DSL::Value) && slot.handle? && @unheld.key?(slot.name)
        made_in = known ? @unheld.delete(slot.name) : nil
        made_on_set = known ? @made_on_sets.delete(slot.name) : nil
        @unheld.clear unless known
        @made_on_sets.clear unless known
        if made_in&.equal?(@builder.statement_mark.container)
          drop_made_on_set(made_on_set, made_in) if made_on_set
          return @holders[slot] = 1
        end

        @holders[slot] = @holders[slot] + 1
      end

      # The kinds of line, and of what a line works out, that cannot look for a slot or read the made-on list
      # of one: no loop, call or wait.
      HELD_AT_ONCE_KINDS = Set[*IR::Unchanging::PARTS.keys, :list_get, :list_set, :set, :add, :sub, :if, :else].freeze

      # The made-on list's set of a slot just taken, +set+ in +container+, taken out where the first
      # place to hold the object holds it before any line can look for a slot: held, the slot is not
      # free whatever its made-on number says, and when the place lets go it sets that number to the
      # pass. Only for a room whose objects hold none, where a full room's search (FullRoom) reads
      # the made-on list of held slots.
      def drop_made_on_set(set, container)
        lines = container.children
        at = lines.index { |line| line.equal?(set) } or return
        return unless lines.drop(at + 1).all? { |line| line.walk.all? { |node| HELD_AT_ONCE_KINDS.include?(node.kind) } }

        lines.delete_at(at)
      end
      private :drop_made_on_set

      # ...and by one less, and so may be free from the next pass on.
      def let_go!(slot)
        @holders[slot] = @holders[slot] - 1
        @made_on[slot] = @pass
      end

      def refuse_other_fields!(place)
        raise Refused.not_built_yet(place, "#{kind_words.sub(/\Aa/, 'A')} with other fields than the others of its class")
      end

      private

      # +field+, the kind of one of the fields, where it may be nil: what is 1 beside a number that is nil.
      def or_nil_read(name, kind, item, slot)
        absent = @absent_lists[name]&.[](slot)
        absent&.discard!
        object = kind == :object
        Kinds::OrNil.new(kind, item, absent: absent, room: object ? held_room(name) : nil, source: object ? field_site(name) : nil)
      end

      # What the field +name+, which holds true or false or a whole number, gives: +item+, and the
      # byte beside it in the slot +slot+.
      def mixed_read(name, item, slot)
        tag = @tags.fetch(name)[slot]
        tag.discard!
        item.discard!
        words = mixed_words?(name) ? words_of(name).dup.freeze : nil
        # What the read gives may be asked of each String known here, and another given on a later
        # line is one it must be asked of too.
        note_words_consumed(name) if words
        Kinds::Mixed.new(@builder, item, tag, nilable: mixed_nil?(name), words: words, source: FieldWords.new(self, name), symbol: mixed_symbol?(name),
                                              fraction: mixed_fraction?(name), slots: slot_reads(name, slot))
      end

      # Does the field +name+ hold Strings, alone or beside numbers?
      def holds_words?(name) = @field_kinds[name] == :words || mixed_words?(name)

      # The numbers of a Template that field +name+ of the object in slot +slot+ holds, read now.
      def slot_reads(name, slot)
        (@slot_lists[name] || []).map { |list| list[slot].tap(&:discard!) }.freeze
      end

      # What the field +name+, which holds one of several objects, gives, +item+ being its number.
      def choice_read(name, item)
        return nil if members(name).empty?

        choice = Kinds::Choice.new(item, members(name), source: field_site(name))
        or_nil?(name) ? Kinds::OrNil.new(:choice, item, choice: choice) : choice
      end

      # What the field +name+ may hold, one of several objects.
      def members(name) = @builder.choices.members_at(field_site(name))

      # Is +value+ an object that is none of the class the field +name+ holds, or may be none?
      def another_class?(name, value)
        kind = @held_kinds.fetch(name)
        case value
        when Kinds::Choice then true
        when Kinds::OrNil then value.choice || value.object_kinds.any? { |each| !each.equal?(kind) }
        when Kinds::Made then !value.kind.equal?(kind)
        else Kinds::MadeVariable.keepable?(value) && !value.instance_of?(kind)
        end
      end

      # The field +name+, which holds objects of one class, is given +value+, one of another: it holds one of several
      # from the next build on.
      def note_choice(name, value, place)
        @builder.choices.note_given(field_site(name), held_room(name), place) if room_named?(@held_kinds.fetch(name).name)
        @builder.choices.note_given(field_site(name), value, place)
        note_left_out(name)
        nil
      end

      # A write of the field +name+ was left out of this build.
      def note_left_out(name)
        @builder.choices.note_undecided(field_site(name))
        @builder.choices.note_choice_found(field_site(name))
      end

      # +value+, of kind +field+ or nil, put in +list+ at +slot+. A number that is nil leaves the list as it is.
      def write_number(list, field, slot, value, place)
        case value
        when DSL::Condition
          @builder.consume_condition(value)
          @builder.record_statement(IR::Build.list_set(list.name, DSL::Value.node_for(slot), value.node))
        when true, false then list[slot] = value ? 1 : 0
        when nil then (number = nil_number(field)) && list[slot] = number
        when Symbol then list[slot] = @builder.state_number(value, place)
        when Kinds::State, Kinds::OrNil then list[slot] = value.handle
        else list[slot] = value
        end
        given = value.is_a?(Kinds::OrNil) ? value.handle : value
        @builder.nil_answers.flow(given, list.name) if given.is_a?(DSL::Value)
      end

      # The number a field of +kind+ holds for nil, or nil for one that has none to spare.
      def nil_number(kind)
        case kind
        when :flag then Kinds::OrNil::NIL_FLAG
        when :state then @builder.nil_state_number
        when :object then Kinds::OrNil::NIL_SLOT
        when :words then @builder.words_number(nil, nil)
        end
      end

      # What the list beside a number holds for +value+, the number's: 1 for nil.
      def absent_number(value)
        return value.absent if value.is_a?(Kinds::OrNil)

        value.nil? ? 1 : 0
      end

      # The field +name+ starts as +sample+, a value of it the room is made from, or a FieldOfKind.
      def note_field_start(name, sample, place)
        sample = nil if sample.is_a?(FieldOfKind) && sample.kind.nil?
        if @builder.choices.choice?(field_site(name))
          note_undecided(name)
          @builder.choices.note_given(field_site(name), sample, place) unless sample.is_a?(FieldOfKind)
          return
        end
        kind = @builder.held_kind(field_site(name), place)
        kind = nil if kind.is_a?(String) && !room_named?(kind)
        kind = :number if kind == :words && mixed_words?(name)
        kind = :number if kind == :state && mixed_symbol?(name)
        kind ||= sample.is_a?(FieldOfKind) ? sample.kind : (sample.nil? ? nil : kind_given(name, sample, place))
        kind = :number if kind == :fraction && mixed_fraction?(name)
        set_kind(name, kind, place) if kind
        @builder.choices.note_given(field_site(name), sample, place) if kind == :choice && !sample.is_a?(FieldOfKind)
      end

      # The fields the builds before found given a fraction after they held whole numbers hold
      # fractions from the start.
      def note_learnt_fractions
        @promoted_fields = @builder.compiled_places.room_fractions(RubyCompiler.class_name(@kind))
        @promoted_fields.each do |name|
          @field_kinds[name] = :fraction if @field_kinds[name] == :number && !mixed_fraction?(name)
        end
      end

      # The places a read of the field +name+ is marked as read from (Places#mark_promoted): the
      # field, where it holds fractions that whole numbers were given too, and what feeds it.
      def sources_of(name)
        own = @promoted_fields.include?(name) && !mixed_fraction?(name) ? [Places::FieldFractionKey.new(kind_name: RubyCompiler.class_name(@kind), field: name)] : []
        own | @builder.fed_sources(field_site(name))
      end

      # The field +name+ is given a number of the other kind by the line at +given_at+, a fraction
      # beside whole numbers or a whole number beside fractions: from the next build the field is
      # one of fractions, and this build, which is thrown away, goes on.
      def note_fraction_field(name, given_at)
        key = Places::FieldFractionKey.new(kind_name: RubyCompiler.class_name(@kind), field: name)
        Messages::BuildStats.current&.note_number_given(key, given_at)
        @builder.compiled_places.note_found(key)
      end

      # The field +name+ is given a place that may hold a fraction beside a whole number: the next
      # build keeps each number as given, and this build, which is thrown away, goes on.
      def note_mixed_fraction_given(name, given_at)
        if (stats = Messages::BuildStats.current)
          key = Places::FieldFractionKey.new(kind_name: RubyCompiler.class_name(@kind), field: name)
          stats.note_number_given(key, given_at, copied: true)
          stats.note_keeps_both(key)
        end
        @builder.note_mixed_fraction(field_site(name))
        nil
      end
      private :note_mixed_fraction_given

      # +value+, a fraction (known or worked out), written into the field +name+ of the object in
      # slot +slot+, which keeps each number as it was given: the fraction's raw number, and
      # FRACTION in the byte beside it.
      def write_mixed_fraction(name, slot, value, place)
        become_mixed!(name)
        raw =
          if value.is_a?(Float)
            DSL::Fraction.scale(value, DSL::Fraction::DEFAULT_BITS)
          else
            unless value.fraction_bits == DSL::Fraction::DEFAULT_BITS
              raise Refused.not_built_yet(place, "A fraction of #{value.fraction_bits} bits beside a whole number in one place,")
            end

            DSL::Value.new(@builder, value.node)
          end
        slot = stepped(:slot, slot)
        @tags.fetch(name)[slot] = Kinds::Mixed::FRACTION
        write_number(@lists.fetch(name), @field_kinds.fetch(name), slot, raw, place)
      end
      private :write_mixed_fraction

      # +value+, a whole number, as the fraction a field of fractions keeps.
      def fraction_of(value) = value.is_a?(DSL::Value) ? value.to_f : Float(value)

      # The field +name+ holds one of several objects.
      def note_undecided(name)
        @builder.choices.note_undecided(field_site(name)) unless @builder.choices.choice?(field_site(name))
        @field_kinds[name] = :choice
      end

      # Can the room of the class named +kind_name+ be asked for? A build that stopped part way may know a
      # field by a class whose room no build has told of yet.
      def room_named?(kind_name) = kind_name == RubyCompiler.class_name(@kind) || @builder.object_room_known?(kind_name)

      # The field +name+ holds values of +kind+ (Kinds.of), or the objects of the class it names.
      def set_kind(name, kind, place)
        return note_undecided(name) if kind == :choice

        if kind.is_a?(String)
          @held_kinds[name] = Object.const_get(kind)
          refuse_object_outside_room!(@held_kinds.fetch(name), place) unless @builder.room_class?(@held_kinds.fetch(name))
          kind = :object
        end
        @field_kinds[name] = kind
      end

      # The kind of +value+, not nil, given to the field +name+, or the name of its class where it is an
      # object of the game's own: one of a room, as a field of a room's object holds.
      def kind_given(name, value, place)
        refuse_object_outside_room!(value.made.kind, place) if value.is_a?(Kinds::OrNil) && value.made
        return value.room ? RubyCompiler.class_name(value.room.kind) : value.kind if value.is_a?(Kinds::OrNil)
        return :number if value.is_a?(Kinds::Mixed)
        return(mixed_words?(name) ? :number : :words) if Kinds::WordsVariable.given?(value)
        return :number if mixed_symbol?(name) && (value.is_a?(Symbol) || value.is_a?(Kinds::State))
        return :choice if value.is_a?(Kinds::Choice) || Kinds.read_only_handle?(value) || (Kinds::MadeVariable.keepable?(value) && !@builder.room_class?(value.class))

        if value.is_a?(Kinds::Made) || Kinds::MadeVariable.keepable?(value)
          kind = value.is_a?(Kinds::Made) ? value.kind : value.class
          refuse_object_outside_room!(kind, place) unless value.is_a?(Kinds::Made) ? value.in_room? : @builder.room_class?(kind)
          return RubyCompiler.class_name(kind)
        end
        Kinds.of(value) or
          raise Refused.not_built_yet(place, "#{Kinds::Variable.class_words(value).sub(/\Aa/, 'A')} in the field `#{name}` of " \
                                             "#{kind_words} that the game makes, keeps or picks as it plays,")
      end

      # The field +name+ is given +value+: where it may be nil the field may hold nil from here on, and where
      # it held nothing but nil it learns its kind. The game is built again from the start knowing either.
      def accept_value(name, value, place)
        Fractions.refuse_unkept_place!(value, place)
        if (value.nil? && mixed?(name)) || (value.is_a?(Kinds::Mixed) && value.nilable?)
          @builder.note_mixed_nil(field_site(name))
        elsif (value.nil? || value.is_a?(Kinds::OrNil)) && !or_nil?(name) && !mixed_nil?(name) && @field_kinds.fetch(name) != :words
          @builder.note_or_nil(field_site(name)) if @field_kinds.fetch(name) || !value.nil?
        end
        unless value.nil? || @field_kinds.fetch(name)
          kind = kind_given(name, value, place)
          kind = :number if kind == :fraction && mixed_fraction?(name)
          kind == :choice ? @builder.choices.note_choice_found(field_site(name)) : @builder.note_held_kind(field_site(name), kind)
          # What was made before held nil in it.
          @builder.note_or_nil(field_site(name)) unless kind == :words || mixed_words?(name)
          set_kind(name, kind, place)
        end
        declare_field(name)
      end

      # The lists of the field +name+ set aside before the game starts, where it has a kind and they are not:
      # one for its values, and one beside a number that may be nil.
      def declare_field(name)
        kind = @field_kinds.fetch(name) or return
        named = :"#{ObjectRoom.list_base(@kind)}_#{name.to_s.delete('@')}"
        beside = %i[number fraction].include?(kind) && or_nil?(name) && !@absent_lists.key?(name)
        tagged = %i[number flag].include?(kind) && mixed?(name) && !@tags.key?(name)
        slotted = holds_words?(name) && (@slot_lists[name]&.size || 0) < Kinds::Template.slots_needed(words_of(name))
        return if @lists.key?(name) && !beside && !tagged && !slotted

        @builder.record_at_boot do
          if slotted
            made = (@slot_lists[name] ||= [])
            (made.size...Kinds::Template.slots_needed(words_of(name))).each do |at|
              made << declare_field_list(:"#{named}_slot#{at}", width: :word)
            end
          end
          holds = (0.0 if kind == :fraction)
          @lists[name] ||= declare_field_list(named, width: width_of_field(name, kind), holds: holds)
          absent = :"#{named}_is_nil"
          @absent_lists[name] = declare_field_list(absent, width: :byte) if beside
          @tags[name] = declare_field_list(:"#{named}_kind", width: :byte) if tagged
        end
      end

      # A list of the room, +options+ as Builder#declare_list takes them: filled with nought, as
      # an object writes a slot's fields when it takes it.
      def declare_field_list(name, **options)
        @builder.note_zero_filled_list(name)
        @builder.declare_list(name, capacity: @capacity, full_of: 0, **options).tap { |list| note_room_lists(list) }
      end
      private :declare_field_list

      # Names +lists+, the room's, as the room in a message: the game wrote the class, and no list.
      def note_room_lists(*lists)
        lists.each { |list| @builder.record_collection_from_array(list.name, room_words) }
      end

      def room_words = "the room for #{@kind.name} objects"
      private :note_room_lists, :room_words

      # Does the field +name+ keep +value+, one that may be nil (Kinds::Mixed.beside_nil?), beside
      # another kind: one it was given already, or the kind it holds?
      def mixes_beside_nil?(name, value)
        kind = @field_kinds.fetch(name)
        mixed?(name) || (Kinds::Mixed.kind_beside_nil(value) != kind && %i[flag number state words].include?(kind))
      end
      private :mixes_beside_nil?

      # Does writing +value+ into the field +name+, of kind +field+, make the field hold true or
      # false and a whole number at different times, or is it one that already does?
      def mixing?(name, field, value)
        !or_nil?(name) && flag_or_number?(field, value) && (mixed?(name) || other_kind?(field, value))
      end

      # Notes the field +name+, of kind +field+, where it may be nil and +value+ is of the other
      # kind of true or false and a whole number: it keeps all three, and the game is built again
      # from the start knowing it.
      def note_nil_beside_two_kinds(name, field, value)
        @builder.note_mixed_nil(field_site(name)) if or_nil?(name) && flag_or_number?(field, value) && other_kind?(field, value)
      end

      # Are a field of kind +field+ and +value+ each true or false, or a whole number?
      def flag_or_number?(field, value) = %i[flag number].include?(field) && Kinds::Variable.mixable?(value)

      def other_kind?(field, value) = value.is_a?(Kinds::Mixed) || Kinds.of(value) != field
      private :mixing?, :note_nil_beside_two_kinds, :flag_or_number?, :other_kind?

      # +value+, true or false or a whole number or one that is either (Kinds::Mixed), written into
      # the field +name+ of the object in slot +slot+: the number, and the byte beside it that says
      # which kind it is now.
      def write_mixed(name, slot, value, place)
        become_mixed!(name)
        slot = stepped(:slot, slot)
        @builder.note_flag_byte if Kinds.of(value) == :flag
        tag = value.is_a?(Kinds::Mixed) ? value.tag : (Kinds.of(value) == :flag ? Kinds::Mixed::FLAG : Kinds::Mixed::NUMBER)
        @tags.fetch(name)[slot] = tag
        write_number(@lists.fetch(name), @field_kinds.fetch(name), slot, value.is_a?(Kinds::Mixed) ? value.handle : value, place)
      end
      private :write_mixed

      # Is +value+ a String, a picked one, or a place that may hold one, given to a field of kind
      # +field+ that holds true or false or a whole number?
      def mixing_words?(_name, field, value)
        return false unless %i[flag number].include?(field)

        Kinds::WordsVariable.given?(value) || (value.is_a?(Kinds::Mixed) && value.words?)
      end
      private :mixing_words?

      # Is +value+ a Symbol, or a place that may hold one, given to a field of kind +field+ that
      # holds true or false or a whole number?
      def mixing_symbol?(field, value)
        return false unless %i[flag number].include?(field)

        value.is_a?(Symbol) || value.is_a?(Kinds::State) || (value.is_a?(Kinds::Mixed) && value.symbol?)
      end
      private :mixing_symbol?

      # The field +name+, which holds Symbols, is given true or false or a whole number: the next
      # build keeps a Symbol beside them, and this build, which is thrown away, goes no further.
      def note_mixed_symbol_given(name)
        @builder.note_mixed_symbol(field_site(name))
        nil
      end
      private :note_mixed_symbol_given

      # +value+, a Symbol or a place that may hold one, written into the field +name+ of the object
      # in slot +slot+, which holds true or false or a whole number: the Symbol's number in the
      # number, and SYMBOL in the byte beside it.
      def write_mixed_symbol(name, slot, value, place)
        @builder.note_mixed_symbol(field_site(name))
        become_mixed!(name)
        return write_mixed(name, slot, value, place) if value.is_a?(Kinds::Mixed)

        slot = stepped(:slot, slot)
        @tags.fetch(name)[slot] = Kinds::Mixed::SYMBOL
        number = value.is_a?(Symbol) ? @builder.state_number(value, place) : value.handle
        write_number(@lists.fetch(name), @field_kinds.fetch(name), slot, number, place)
      end
      private :write_mixed_symbol

      # The field +name+, which holds Strings, is given true or false or a whole number: the next
      # build keeps a String beside them, and this build, which is thrown away, goes no further.
      def note_mixed_words_given(name)
        @builder.note_mixed_words(field_site(name))
        nil
      end
      private :note_mixed_words_given

      # +value+, a String or a picked one or a place holding either a String or other kinds, written
      # into the field +name+ of the object in slot +slot+, which holds true or false or a whole
      # number: the String's number in the number, and WORDS in the byte beside it.
      def write_mixed_words(name, slot, value, place)
        become_mixed_words!(name)
        text = Kinds::WordsVariable.template_text?(value)
        words = value.is_a?(Kinds::Words) ? value.strings : (value.is_a?(Kinds::Mixed) ? value.words : [value])
        Kinds::WordsVariable.refuse_growth_from_itself!(place, value, FieldWords.new(self, name), words_of(name))
        words.each { |each| note_words_given(name, each, place) } unless text
        if value.is_a?(Kinds::Mixed)
          slot = stepped(:slot, slot)
          store_slots(name, slot, value.slots) if value.words?
          return write_mixed(name, slot, value, place)
        end

        slot = stepped(:slot, slot)
        @tags.fetch(name)[slot] = Kinds::Mixed::WORDS
        write_number(@lists.fetch(name), @field_kinds.fetch(name), slot, words_number_written(name, slot, value, place), place)
      end
      private :write_mixed_words

      # The field +name+ is given a String beside true or false or a whole number: where the build
      # did not know it, the game is built again from the start knowing it, and this build goes on.
      def become_mixed_words!(name)
        @builder.note_mixed_words(field_site(name))
        become_mixed!(name)
      end
      private :become_mixed_words!

      # nil written into the field +name+ of the object in slot +slot+, which holds true or false
      # and a whole number: 0 in the number and NIL in the byte beside it. A field that this build
      # began as one of Symbols or fractions, and found to mix, has no byte yet: the next build,
      # which starts knowing it, does.
      def write_mixed_nil(name, slot, place)
        return @builder.note_mixed_nil(field_site(name)) unless %i[flag number].include?(@field_kinds.fetch(name))

        become_mixed!(name)
        slot = stepped(:slot, slot)
        @tags.fetch(name)[slot] = Kinds::Mixed::NIL
        write_number(@lists.fetch(name), @field_kinds.fetch(name), slot, 0, place)
      end
      private :write_mixed_nil

      # The field +name+ is given the other of true or false and a whole number: where the build did
      # not know it, the game is built again from the start knowing it, and this build goes on with
      # it known.
      def become_mixed!(name)
        @builder.note_mixed(field_site(name))
        declare_field(name)
      end
      private :become_mixed!

# The width of the list that keeps the field +name+, of kind +kind+: what a Struct's `narrow` names for a field
# holding a number, as it does for a field of a pool (DSL::StructSettings), and else the kind's own.
      def width_of_field(name, kind)
        # A field that holds true or false and a whole number keeps the number's width, whichever it
        # started as.
        kind = :number if kind == :flag && mixed?(name)
        # A String's number is kept whole, whatever the field is narrowed to.
        narrowed = kind == :number && !mixed_words?(name) ? DSL::StructSettings.widths_of(@kind)[name] : nil
        return @builder.words_width if kind == :words

        narrowed || WIDTHS.fetch(kind)
      end

      # +value+, an object of the room the field +name+ holds numbers of, or nil, written into the field of
      # the object in slot +slot+: one more holder of it, and one fewer of what the field held. The new
      # one is held first, since they may be one object.
      def write_object(name, slot, value, place, new:)
        number = stepped(:number, number_written(name, value, place))
        room = held_room(name)
        slot = stepped(:slot, slot)
        @builder.choices.note_given(field_site(name), value, place)
        branch_if_slot(number, value.is_a?(Kinds::OrNil)) { room.hold!(number, by: field_holder(name)) } unless value.nil?
        each_held_slot(name, slot) { |held_in, held| held_in.let_go!(held) } unless new
        @lists.fetch(name)[slot] = number
        note_object_written(name, value)
      end

      # A line that asks the field +name+ for nil asks the reads +value+ came from, which the number
      # kept above, read once into a variable of one step, does not tell.
      def note_object_written(name, value)
        list = @lists.fetch(name).name
        @builder.nil_answers.note_asked(list) if or_nil?(name)
        @builder.nil_answers.flow(value, list) unless value.nil?
      end
      private :note_object_written

      # +value+, one of several objects or nil, written into the field +name+ of the object in slot +slot+, as
      # #write_object writes one of a class.
      def write_choice(name, slot, value, place, new:)
        choices = @builder.choices
        value = Kinds::ChoiceVariable.accepted(@builder, field_site(name), value, place)
        choices.note_given(field_site(name), value, place)
        number = stepped(:number, choices.kept_number_of(value))
        slot = stepped(:slot, slot)
        choices.hold!(value, number, by: field_holder(name))
        each_held_slot(name, slot) { |held_in, held| held_in.let_go!(held) } unless new
        @lists.fetch(name)[slot] = number
      end

      # The Strings the field +name+, which holds Strings, may hold, as far as this build has seen.
      def words_of(name) = (@field_words ||= {})[name] ||= @builder.words_at(field_site(name)).dup

      # The field +name+ has been read into a call or a test (Kinds::Words#consume!): a String it is
      # given after that makes the game be built again knowing it.
      public def note_words_consumed(name) = (@words_consumed ||= {})[name] = true

      # Runs the block, which works out a call from a read of the field +name+: a String the field
      # is given in it is made from itself.
      public def while_words_read(name)
        @words_being_read ||= Hash.new(0)
        @words_being_read[name] += 1
        yield
      ensure
        @words_being_read[name] -= 1
      end

      # A read of the field +name+, which holds Strings, for what Kinds::Words asks of its source.
      FieldWords = Data.define(:room, :name) do
        def note_consumed = room.note_words_consumed(name)
        def while_read(&) = room.while_words_read(name, &)
      end

      # +value+, a String, a picked String, or nil, written into the field +name+ of the object in
      # slot +slot+: the number of the String in the game's table, in a byte.
      def write_words(name, slot, value, place)
        unless value.nil? || Kinds::WordsVariable.given?(value)
          raise Refused.not_built_yet(place, "A field of #{kind_words} that holds a String, then is given #{Kinds::Variable.class_words(value)},")
        end

        Kinds::WordsVariable.refuse_growth_from_itself!(place, value, FieldWords.new(self, name), words_of(name))
        slot = stepped(:slot, slot)
        @lists.fetch(name)[slot] = words_number_written(name, slot, value, place)
      end
      private :write_words

      # The number of +value+ in the game's table of Strings, which a field +name+ keeps for the
      # object in slot +slot+. Where +value+ is words with numbers in them, those go into the
      # field's slot lists, and a Template is the entry in the table.
      def words_number_written(name, slot, value, place)
        if Kinds::WordsVariable.template_text?(value)
          template, numbers = Kinds::Template.of_text(value, place)
          note_words_given(name, template, place)
          store_slots(name, slot, numbers)
          return @builder.words_number(template, place)
        end

        (value.is_a?(Kinds::Words) ? value.strings : [value]).each { |words| note_words_given(name, words, place) }
        value.consume! if value.is_a?(Kinds::Words)
        store_slots(name, slot, value.slots) if value.is_a?(Kinds::Words)
        value.is_a?(Kinds::Words) ? value.handle : @builder.words_number(value, place)
      end
      private :words_number_written

      # +numbers+, those of a Template, put in the slot lists of the field +name+ at +slot+.
      def store_slots(name, slot, numbers)
        lists = @slot_lists[name] || []
        numbers.each_with_index { |number, at| lists[at][slot] = number if lists[at] }
      end
      private :store_slots

      # +words+ may be held by the field +name+ from here on. One a line has already read the field
      # for makes the game be built again from the start knowing it.
      def note_words_given(name, words, place)
        known = words_of(name)
        return if known.include?(words)

        reading = (@words_being_read ||= Hash.new(0))[name].positive?
        Kinds::WordsVariable.refuse_unending!(place) if reading
        @builder.note_words(field_site(name), words) if (@words_consumed ||= {})[name]
        # The lists that hold a Template's numbers are made before the game starts, so a Template
        # with more numbers than they hold is known from the start of the next build.
        @builder.note_words(field_site(name), words) if words.is_a?(Kinds::Template) && words.slot_count > (@slot_lists[name]&.size || 0)
        known << words
      end
      private :note_words_given

      # The number of the slot of +value+, an object given to the field +name+.
      def number_written(name, value, place)
        return Kinds::OrNil::NIL_SLOT if value.nil?

        kind = @held_kinds.fetch(name)
        return value.handle if value.is_a?(Kinds::OrNil) && value.room.equal?(held_room(name))
        if value.is_a?(Kinds::Made) && value.kind.equal?(kind)
          refuse_object_outside_room!(kind, place) unless value.in_room?
          return value.slot_number
        end
        refuse_other_object!(name, value, place) unless value.instance_of?(kind) && Kinds::MadeVariable.keepable?(value)

        # An object setup made, which a name the game never changes reached.
        room = held_room(name)
        room.held_start_slot(value, place)
      end

      def refuse_other_object!(name, value, place)
        held = @held_kinds.key?(name) ? Kinds::Variable.kind_words(@held_kinds.fetch(name)) : Kinds::Variable::KIND_WORDS.fetch(@field_kinds.fetch(name))
        raise Refused.not_built_yet(place, "A field of #{kind_words} that holds #{held}, then is given #{Kinds::Variable.class_words(value)},")
      end

      # The objects of +kind+ are held by a field of an object in a room, so each must be one of a
      # room too: the build starts again with its class in one. A class in a room already has an
      # object outside it only where a `once` made it.
      def refuse_object_outside_room!(kind, place)
        if RubyCompiler.class_name(kind).nil?
          raise Refused.not_built_yet(place, "An object of a class with no name, kept in a field of #{kind_words},")
        end
        raise Making::NeedsRoom.new(kind, @builder) unless @builder.room_class?(kind)

        raise Refused.not_built_yet(place, "#{Kinds::Variable.kind_words(kind).sub(/\Aa/, 'A')} that a `once` makes as the game plays, " \
                                           "kept in a field of #{kind_words},")
      end

      # What the last object of slot +found+ still holds, let go of, where FullRoom has not.
      def let_go_of_freed_fields!(found)
        freed = @made_on[found] > PASS_HOLDING_NOTHING
        freed.open_branch
        let_go_of_fields!(found)
        @builder.close_branch
      end
    end
  end
end
