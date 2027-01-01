# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Objects made in per-frame code, mixed into Walk: every `new` of a game's own class, and every
    # `dup`, `clone` and Data's `with`, is a making site. Ruby makes a new object each time such a
    # line runs, and so does the game.
    #
    # ### Kept by value
    #
    # The object is held by the walk as its fields (Kinds::Made), never made as a real Ruby object:
    # a Struct's or Data's members from the arguments, as Ruby's own `new` sets them, or the
    # instance variables a game's `initialize`, walked, sets. A place that keeps it keeps its
    # fields, a variable each (Kinds::MadeVariable), so `pos = pos + vel` costs what the same sums
    # written out by hand cost.
    #
    # Two copies of a value are the same to Ruby as long as nothing can tell them apart, and the
    # walk refuses all that could. Only `initialize` may set a field: a change after it is made
    # (`v.x = 3`, a method that changes `@count`) is refused, since it would show through every
    # name for the object. `equal?`, `object_id` and `hash`, which tell an object from an equal
    # copy, are refused too. A made object handed anywhere the walk cannot follow it (a verb, a
    # core method, a setup Array) is refused, so no real Ruby code ever holds one.
    #
    # An object setup made that a place the game changes held first is that place's start
    # (Places#kept_start), and the place keeps a copy of its fields from power-on. Its own fields
    # changed through another name would show through the place in Ruby, so that is refused.
    #
    # ### Made once
    #
    # `once { Counter.new(level) }` made as the game plays gives one object, made on the pass the
    # once runs, which the game may change after: its fields are put in variables of their own
    # (#placed_once_answer), and every name for it is that one object.
    #
    # ### Objects that change after they are made: a room the build can see
    #
    # A site whose objects have a field written after they are made (`v.x = 3`, a `bump` that
    # changes `@count`) cannot keep them by value, since Ruby shows the change through every name
    # for the object. Such a site is found as the walk goes: the first write after making stops the
    # build (ChangedAfterMade), which starts again with the site marked, as a once made as the game
    # plays does. In the build after, every object the site makes is a slot of the site's room: a
    # variable for each field, set where the object is made, and every name for it the one object
    # (Kinds::Made#roomed?, Kinds::HeldObject). Each time the walk meets the site is a slot of its
    # own, so `3.times { KeptCounter.new(i) }` gone round while building is three.
    #
    # That is exact while no slot can hold two objects at once. An object no place outlives the
    # pass with is gone when the pass ends, and the next pass makes it again in the same slot.
    # What would put two of a site's objects in one slot (a place that lasts past the pass, a
    # local given a second, a loop the game runs or a verb's block, where every round is the same
    # slot) stops the build instead (NeedsRoom), which starts again with the class in a room of
    # many slots.
    #
    # ### A room of many slots
    #
    # Every object of such a class is a slot of its class's ObjectRoom, found as the game plays,
    # with the places that last past the pass counted as its holders (#place_in_room!). An object
    # setup made of the class has a slot of its own from power-on, which every name for it reaches
    # (#slot_of_setup_object).
    #
    # A field of such an object may hold another, whose class then has a room too: the field holds the
    # number of its slot, and is one of its holders (ObjectRoom#write).
    #
    # Method: malloc removal, as RPython does it: an object that never leaves is only its fields.
    module Making
      # A making site: the file, where the call that makes the object starts in it, and the name
      # of the class it makes (nil for a class with no name). One line can make objects of many
      # classes, as a loop over a game's part classes does, and one class's objects changing after
      # they are made says nothing of another's. The same from one build of the game to the next.
      Site = Data.define(:file, :offset, :kind_name)

      # An object made at one of +sites+ (the sites the place holding it may have it from) has a
      # field written after it is made, which +builder+ found while it built the game: the build
      # ends here and starts again with those sites' objects kept in variables
      # (RubyCompiler.build_onces_known). An Exception outside StandardError, so no `rescue` in the
      # game's setup code catches it.
      class ChangedAfterMade < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :sites, :builder

        def initialize(sites, builder)
          @sites = sites
          @builder = builder
          super("an object made as the game plays is changed after it is made")
        end
      end

      # The objects of +kind+, a class, need a room of many slots (ObjectRoom), which +builder+ found
      # while it built the game: one is kept in a place that lasts past the pass, made in a loop
      # the game runs or a verb's block, or given to a local that held another. The build ends here
      # and starts again with every object of the class in its room
      # (RubyCompiler.build_onces_known). An Exception outside StandardError, as ChangedAfterMade is.
      class NeedsRoom < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :kind, :builder

        def initialize(kind, builder)
          @kind = kind
          @builder = builder
          super("the objects of #{kind} need a room of many slots")
        end
      end

      # The core methods that copy an object, given no arguments.
      COPY_METHODS = %i[dup clone].freeze

      # The methods Ruby's `dup` and `clone` call on the copy, and the classes whose own are Ruby's:
      # a game's own one copies some other way than field for field.
      COPY_HOOKS = %i[initialize_copy initialize_dup initialize_clone].freeze
      RUBY_COPY_OWNERS = [Kernel, BasicObject, Object, Struct, Data].freeze

      # The questions that tell an object from an equal copy of it.
      IDENTITY_METHODS = %i[equal? object_id __id__ hash].freeze

      # The classes whose `==` and `eql?` are Ruby's own: of members, or of the object itself.
      RUBY_EQUALITY_OWNERS = [Struct, Data, Kernel, BasicObject].freeze

      # What a call gives where it is no making site.
      NOT_MADE = Object.new.freeze

      private

      def made?(value) = value.is_a?(Kinds::Made)

      # Does +value+ hold a made object, itself or as an item of an Array or a Hash?
      def holds_made?(value)
        case value
        when Kinds::Made then true
        when Array then value.any? { |item| holds_made?(item) }
        when Walk::PlayedArray then value.items.any? { |item| holds_made?(item) }
        else false
        end
      end

      # --- a Struct read whole ---

      # The questions of a Struct's members that Ruby's own Struct answers.
      STRUCT_READS = %i[[] dig to_a values deconstruct values_at size length sum].freeze

      # The walks of a Struct's members that take a block, as Struct and Enumerable give them.
      STRUCT_WALKS = %i[each each_pair].freeze

      # Is +name+ asked of +receiver+, a Struct, one of STRUCT_READS that Struct itself answers,
      # with arguments of a kind it can read from the build (a name or a place that is known)?
      def struct_read?(receiver, name, arguments, keywords)
        return false unless STRUCT_READS.include?(name) && keywords.empty?

        kind = made_kind(receiver)
        return false unless kind.is_a?(Class) && kind < Struct && !kind.name.to_s.start_with?("VBlank::")
        return false unless [Struct, Enumerable].include?(kind.instance_method(name).owner)

        arguments.all? { |given| given.is_a?(Integer) || given.is_a?(Symbol) || given.is_a?(String) }
      end

      # Is +name+ asked of +receiver+, a Struct, with a block, a walk of its members that Struct
      # itself gives?
      def struct_walk?(receiver, name, arguments, keywords)
        return false unless STRUCT_WALKS.include?(name) && arguments.empty? && keywords.empty?

        kind = made_kind(receiver)
        kind.is_a?(Class) && kind < Struct && !kind.name.to_s.start_with?("VBlank::") && kind.instance_method(name).owner.equal?(Struct)
      end

      # `object.each_pair { |member, value| ... }` at +node+: the block walked once for each member,
      # handed its name and what it holds when the walk gets there, as Ruby reads each as it yields
      # it. It gives the Struct.
      def struct_each_pair(node, object, block)
        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `each_pair`") if jump
        made_kind(object).members.each do |member|
          given = [member, field(node, object, member)]
          in_written_out_round(block_locals(block, given)) { block.body && value(block.body) }
        end
        object
      end

      # What a Struct's members hold, given by Ruby's `[]`, `dig`, `to_a`, `values`,
      # `deconstruct` or `values_at`: each member read as `object.member` is, in order. A name or
      # place the Struct has no member for stops the game with Ruby's own error.
      def struct_read(node, object, name, arguments)
        members = made_kind(object).members
        case [name, *arguments]
        in [:to_a | :values | :deconstruct] then struct_members_as_array(node, object)
        in [:size | :length] then members.size
        in [:sum] then apply(node, struct_members_as_array(node, object), :sum, [], {})
        in [:values_at, *places]
          make_array(node, places.map { |given| taken(struct_member_read(node, object, members, given)) })
        in [:[] | :dig, given] then struct_member_read(node, object, members, given)
        else refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.class_words(object)} given more than one name or place")
        end
      end

      def struct_members_as_array(node, object)
        items = made_kind(object).members.map { |member| taken(field(node, object, member)) }
        refuse_made_in_written_array!(node, items)
        make_array(node, items)
      end

      # Is +value+ one of several sprites or backgrounds setup made? Each is one object, whatever
      # name it is read by.
      def choice_of_handles?(value) = value.is_a?(Kinds::Choice) && value.members.all? { |each| Kinds.read_only_handle?(each.object) }

      def refuse_made_in_written_array!(node, items)
        return unless items.any? { |item| made?(item) || (item.is_a?(Order::Taken) && choice_of(item.value) && !choice_of_handles?(item.value)) }

        refuse_not_built!(node, "A Struct that holds objects made as the game plays or one of several, read whole with `to_a`,")
      end

      # The member of +object+ that +given+, a name or a place, says, or a stop of the game where it
      # says none.
      def struct_member_read(node, object, members, given)
        member = given.is_a?(Integer) ? members[given] : members.find { |each| each.to_s == given.to_s }
        return field(node, object, member) if member && (!given.is_a?(Integer) || given >= -members.size)
        return @builder.stop_here!("#{place(node)}: no member '#{given}' in struct (NameError)") unless given.is_a?(Integer)

        size = members.size
        message = given.negative? ? "offset #{given} too small for struct(size:#{size})" : "offset #{given} too large for struct(size:#{size})"
        @builder.stop_here!("#{place(node)}: #{message} (IndexError)")
      end

      # +name+ on +receiver+ where it makes an object: `new` of a game's class, a copy, or a Data's
      # `with`. NOT_MADE where it does not.
      def making_call(node, receiver, name, arguments, keywords)
        return receiver.members if name == :members && arguments.empty? && keywords.empty? && members_class?(receiver)
        return make_new(node, receiver, arguments, keywords) if name == :new && game_class?(receiver)
        return copy_object(node, receiver, name, arguments, keywords) if COPY_METHODS.include?(name) && copyable?(receiver, name)
        return copy_data_with(node, receiver, arguments, keywords) if name == :with && data_with?(receiver)

        NOT_MADE
      end

      # Is +receiver+ a Struct or Data class of the game's own, whose `members` are the names it was
      # defined with?
      def members_class?(receiver)
        receiver.is_a?(Class) && (receiver < Struct || receiver < Data) && !receiver.name.to_s.start_with?("VBlank::")
      end

      # Is +kind+ a class of the game's own, whose `new` is Ruby's own?
      def game_class?(kind)
        return false unless kind.is_a?(Class) && !kind.name.to_s.start_with?("VBlank::")
        return false if kind.equal?(Struct) || kind.equal?(Data) || Kinds::MadeVariable::UNKEPT_CLASSES.any? { |core| kind <= core }

        maker = method_of(kind, :new)
        maker && !game_source?(maker)
      end

      # `kind.new(...)`: a Struct's or Data's members set from +arguments+ or +keywords+ as Ruby's own
      # `initialize` sets them, or a game class's `initialize` walked with the new object as `self`.
      def make_new(node, kind, arguments, keywords)
        Refused.own_identity!(kind, place(node)) if Kinds.own_identity?(kind)
        refuse_made_items!(node, arguments, keywords)
        initializer = InitializeWatch.written_initialize(kind)
        fields =
          if kind <= Data then data_fields(node, kind, initializer, arguments, keywords)
          elsif kind <= Struct then struct_fields(node, kind, initializer, arguments, keywords)
          end
        return make_object(node, kind, fields) if fields

        arguments, keywords = data_keywords(node, kind, arguments, keywords) if kind <= Data
        make_by_initialize(node, kind, initializer, arguments, keywords)
      end

      # Data's `new` hands its own `initialize` a keyword for each argument it was given by place.
      def data_keywords(node, kind, arguments, keywords)
        return [arguments, keywords] if arguments.empty?

        refuse_not_built!(node, "`#{kind}.new` given places and keywords") unless keywords.empty?
        refuse_not_built!(node, "`#{kind}.new` given more than its #{kind.members.size} members") if arguments.size > kind.members.size
        [[], kind.members.first(arguments.size).zip(arguments).to_h]
      end

      # A new object of +kind+ holding +fields+, made by the call at +node+ and held by this walk:
      # kept by value, or a slot of the site's room where its objects change after they are made.
      # Ruby works out every field whether or not anything reads it after, so a field nothing reads
      # is no number thrown away (Walk#unused_until_asked).
      def make_object(node, kind, fields)
        @builder.note_thing_made_in_play(kind, place(node)) if kind < Struct && !DSL::StructSettings.drawing_of(kind).empty?
        site = making_site(node, kind)
        made = Kinds::Made.new(kind, fields, made_here: true, sites: [site].freeze)
        return place_in_room!(node, made) if @builder.room_class?(kind)
        return room_slot!(node, made) if @builder.changing_site?(site)

        fields.each_value { |held| unused_until_asked(held) }
        taken(made)
      end

      # The making site of the call at +node+.
      def making_site(node, kind)
        Site.new(file: @found.file, offset: node.location.start_offset, kind_name: RubyCompiler.class_name(kind))
      end

      # +made+, an object of a site whose objects change after they are made, given a slot of the
      # site's room: a variable for each field, holding what it was made with. Refused where the
      # slot would be one for every round of a loop the game runs.
      def room_slot!(node, made)
        # Every round would be the same slot: the class needs a room of many.
        raise NeedsRoom.new(made.kind, @builder) if repeating?

        variables = made.fields.to_h do |name, held|
          [name, ordinary_or_fixed_field(node, name, settled(held, node))]
        end
        made.place_in!(variables)
        made
      end

      # +made+, a new object of a class whose objects live in a room of many slots (ObjectRoom),
      # given a slot no object holds: each field written into the room's list at its number, which
      # the game works out as it plays.
      def place_in_room!(node, made)
        fields = made.fields.transform_values { |held| settled(held, node) }
        room = @builder.object_room_for(made.kind, fields, place(node))
        room.refuse_other_fields!(place(node)) unless room.fits?(fields)
        slot = room.take_slot!(place(node))
        fields.each { |name, value| room.write(name, slot, value, place(node), new: true) }
        made.put_in_room!(room, slot)
        made
      end

      # +made+, its `initialize` walked, kept in variables where its site's objects change after
      # they are made.
      def finish_made_object(node, made)
        made.built!
        return place_in_room!(node, made) if @builder.room_class?(made.kind)

        @builder.changing_site?(made.sites.first) ? room_slot!(node, made) : taken(made)
      end

      def data_fields(node, kind, initializer, arguments, keywords)
        return nil unless initializer.owner.equal?(Data)

        members = kind.members
        if keywords.empty?
          refuse_not_built!(node, "`#{kind}.new` given #{arguments.size} of its #{members.size} members") unless arguments.size == members.size
          return members.zip(arguments).to_h
        end
        refuse_not_built!(node, "`#{kind}.new` given other keywords than its members") unless arguments.empty? && keywords.keys.sort == members.sort

        members.to_h { |member| [member, keywords.fetch(member)] }
      end

      def struct_fields(node, kind, initializer, arguments, keywords)
        refuse_not_built!(node, "`new` of #{kind}, which has an `initialize` of its own,") unless initializer.owner.equal?(Struct)

        members = kind.members
        if keywords.empty? && !kind.keyword_init?
          refuse_not_built!(node, "`#{kind}.new` given more than its #{members.size} members") if arguments.size > members.size
          return members.each_with_index.to_h { |member, at| [member, arguments[at]] }
        end
        unless arguments.empty? && kind.keyword_init? != false && (keywords.keys - members).empty?
          refuse_not_built!(node, "`#{kind}.new` given `#{node.arguments.slice}`")
        end
        members.to_h { |member| [member, keywords[member]] }
      end

      # A game class's object, its `initialize` walked with the object being made as `self`: the
      # instance variables it sets are the object's fields.
      def make_by_initialize(node, kind, initializer, arguments, keywords)
        sites = [making_site(node, kind)].freeze
        made = Kinds::Made.new(kind, {}, building: true, made_here: true, sites: sites)
        made.built_in = @builder.statement_mark.container
        if initializer.owner.equal?(BasicObject)
          refuse_not_built!(node, "`#{kind}.new` given arguments its `initialize` does not take") unless arguments.empty? && keywords.empty?
        else
          refuse_not_built!(node, "`new` of #{kind}, whose `initialize` is not written in the game") unless game_source?(initializer)
          walk_method(node, made, initializer, arguments, keywords)
        end
        finish_made_object(node, made)
      end

      # A made object's field values, never a made object itself: an Array or Range the walk keeps
      # as its own is the collections' work.
      def refuse_made_items!(node, arguments, keywords)
        given = [*arguments, *keywords.values].find { |each| each.is_a?(Walk::PlayedArray) || each.is_a?(Walk::PlayedRange) }
        refuse_not_built!(node, "An object made from #{Kinds::Variable.class_words(given)} of values the game works out") if given
        refuse_not_built!(node, "An object made from an Array made in per-frame code that the game changes") if [*arguments, *keywords.values].any? { |each| made_here_array?(each) }
        being_made = [*arguments, *keywords.values].find { |each| made?(each) && each.building? }
        Kinds::MadeVariable.refuse_building!(being_made, place(node)) if being_made
      end

      # Is +value+ an Array made in per-frame code that the game changes, one of several, or one or nil?
      def made_here_array?(value) = value.is_a?(MadeArrayRoom) || value.is_a?(PooledArray) || (or_nil?(value) && !value.array.nil?)

      # Is +name+ on +receiver+ Ruby's own copy of an object the walk can keep by value?
      def copyable?(receiver, name)
        return false unless made?(receiver) || Kinds::MadeVariable.keepable?(receiver)

        method_of(receiver, name)&.owner.equal?(Kernel)
      end

      # `receiver.dup` or `receiver.clone`: a new object holding what each field holds now.
      def copy_object(node, receiver, name, arguments, keywords)
        refuse_not_built!(node, "`#{name}` given `#{node.arguments.slice}`") unless arguments.empty? && keywords.empty?
        refuse_not_built!(node, "`#{name}` of an object still being made") if made?(receiver) && receiver.building?
        kind = made_kind(receiver)
        if COPY_HOOKS.any? { |hook| !RUBY_COPY_OWNERS.include?(kind.instance_method(hook).owner) }
          refuse_not_built!(node, "`#{name}` of #{Kinds::Variable.kind_words(kind)}, which copies itself its own way,")
        end

        make_object(node, made_kind(receiver), read_fields(node, receiver))
      end

      # Is +receiver+ a Data whose `with` is Data's own?
      def data_with?(receiver)
        kind = made_kind(receiver)
        return false unless kind.is_a?(Class) && kind <= Data && (made?(receiver) || Kinds::MadeVariable.keepable?(receiver))

        method_of(receiver, :with)&.owner.equal?(Data)
      end

      # `reading.with(level: 2)`: a new Data holding +keywords+ for the members they name and what
      # the receiver holds for the rest. Given nothing, Ruby gives the receiver itself.
      def copy_data_with(node, receiver, arguments, keywords)
        kind = made_kind(receiver)
        refuse_made_items!(node, arguments, keywords)
        refuse_not_built!(node, "`with` given `#{node.arguments.slice}`") unless arguments.empty? && (keywords.keys - kind.members).empty?
        return receiver if keywords.empty?

        initializer = InitializeWatch.written_initialize(kind)
        return make_object(node, kind, read_fields(node, receiver).merge(keywords)) if initializer.owner.equal?(Data)

        make_by_initialize(node, kind, initializer, [], read_fields(node, receiver).merge(keywords))
      end

      def made_kind(receiver) = made?(receiver) ? receiver.kind : receiver.class

      # What each field of +object+, made or setup's, holds now: an object of a room is its slot.
      def read_fields(node, object)
        names = made?(object) ? object.fields.keys : Kinds::MadeVariable.fields_of(object).keys
        names.to_h do |name|
          held = field(node, object, name)
          [name, room_object?(held) ? slot_of_setup_object(held, node) : held]
        end
      end

      # --- calls on a made object ---

      # +name+ asked of +made+, a made object: its class's method walked, a member or attribute
      # read, or one of Ruby's own methods that cannot tell it from an equal copy.
      def made_call(node, made, name, arguments, keywords)
        return drawn_thing_verb(node, made, name, arguments, keywords) if drawn_thing_verb?(made, name)

        answer = making_call(node, made, name, arguments, keywords)
        return answer unless answer.equal?(NOT_MADE)

        unless method_of(made, name)
          unless made.kind.instance_method(:method_missing).owner.equal?(BasicObject)
            refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.kind_words(made.kind)}, which answers methods it has not got,")
          end
          refuse_verb_of_game!(node, made)
          return no_method_stop(node, name, "an instance of #{made.kind}")
        end

        answer = part_call(node, made, name, arguments, keywords)
        return answer unless answer.equal?(Methods::NOT_A_PART)

        made_core_call(node, made, name, arguments)
      end

      # Ruby's own method +name+ asked of +made+. Only reached where the class has no method of
      # that name of its own (#made_call asks Methods#part_call first, which walks a game's `nil?`,
      # `!`, `==` or `frozen?`), so the answers here are what Ruby's own Kernel, BasicObject, Struct
      # and Data give: `nil?` and `!` false, `frozen?` true for a Data.
      def made_core_call(node, made, name, arguments)
        case name
        when :==
          refuse_argument_count!(node, name, arguments, 1)
          made.members? ? compare_members(node, made, arguments.first) : same_object_or_refuse!(node, made, name, arguments.first)
        when :!=
          # Ruby's own `!=` asks the object's `==`, which may be the game's.
          !truth(apply(node, made, :==, arguments, {}))
        when :===
          refuse_argument_count!(node, name, arguments, 1)
          member_test(node, made, arguments.first, :==)
        when :equal? then same_object_or_refuse!(node, made, name, arguments.first)
        when :eql?
          refuse_argument_count!(node, name, arguments, 1)
          made.members? ? compare_members(node, made, arguments.first, :eql?) : same_object_or_refuse!(node, made, name, arguments.first)
        when :nil?, :! then false
        when :class
          note_class_asked(node, made, "`class`")
          made.kind
        when :itself then made
        when :frozen?
          refuse_not_built!(node, "`frozen?` on #{Kinds::Variable.kind_words(made.kind)} made as the game plays") unless made.kind <= Data
          true
        when :is_a?, :kind_of?, :instance_of?
          refuse_argument_count!(node, name, arguments, 1)
          kind = arguments.first
          refuse_not_built!(node, "`#{name}` given #{kind.inspect}") unless kind.is_a?(Module)
          note_class_asked(node, made, "`#{name}`")
          name == :instance_of? ? made.kind.equal?(kind) : made.kind <= kind || false
        when *IDENTITY_METHODS then refuse_identity!(node, made, name)
        else refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.kind_words(made.kind)} made as the game plays")
        end
      end

      # Is +made+ the same object as +other+? Known for an object kept in variables, a once's or a
      # slot of a room, which is one object wherever it is held, and never one kept by value; two
      # objects kept by value may be copies of one.
      def same_object_or_refuse!(node, made, name, other)
        # A record read from its Array's tables is no slot and no setup object, and which item it is passes on to no copy.
        return refuse_identity!(node, made, name) if [made, other].any? { |each| made?(each) && each.from_records? }
        return same_slot?(node, made, other) if made.in_room? || (made?(other) && other.in_room?)
        return false unless made?(other) || Kinds::MadeVariable.keepable?(other)
        return made.equal?(other) if made.placed? && (!made?(other) || other.placed?)
        return false if made?(other) && (made.placed? || other.placed?)
        # Objects in a room are one object under every name, so the question has Ruby's answer there.
        raise NeedsRoom.new(made.kind, @builder) if RubyCompiler.class_name(made.kind) && !@builder.room_class?(made.kind)

        refuse_identity!(node, made, name)
      end

      # Are +made+ and +other+, one of them in a room of many slots, one object: the same room's,
      # in one slot? A test the game makes. An object kept by value that started as one setup made may
      # be that one, so the class needs a room to say.
      def same_slot?(node, made, other)
        if made?(made) && made.value? && Kinds::MadeVariable.keepable?(other) && made.kind.equal?(other.class) && !room_object?(other)
          raise NeedsRoom.new(made.kind, @builder)
        end
        made = slot_of_setup_object(made, node) if room_object?(made)
        other = slot_of_setup_object(other, node) if room_object?(other)
        return false unless made?(made) && made?(other) && made.in_room? && other.in_room? && made.room.equal?(other.room)

        apply(node, made.slot_number, :==, [other.slot_number], {})
      end

      # Is +value+ an object setup made whose class lives in a room of many slots in this build?
      # Every name for it reaches its slot (#slot_of_setup_object), where the game keeps its fields.
      def room_object?(value) = Kinds::MadeVariable.keepable?(value) && @builder.room_class?(value.class)

      # +object+, one setup made whose class lives in a room (#room_object?), met through a name the
      # game never changes, as the object of its slot: the one it holds from power-on, the same for
      # every name, and held for the whole game (ObjectRoom#held_start_slot).
      def slot_of_setup_object(object, node)
        room = @builder.object_room_holding(object, place(node))
        Kinds::Made.in_room(room, room.held_start_slot(object, place(node)))
      end

      # `object.equal?(other)` on +object+, a part setup made whose `equal?` is Ruby's own: known,
      # since a name per-frame code does not change holds the same object on every pass, or a
      # test of two slots where +other+ is an object of a room.
      def setup_object_identity(node, object, other)
        return same_slot?(node, other, object) if made?(other) || room_object?(object)
        return false if played?(other)

        object.equal?(other)
      end

      # Is +name+ asked of +receiver+, a part setup made, one of the questions Ruby's own methods answer
      # of any object from its class or its members (#setup_object_call)?
      def setup_object_call?(receiver, name, arguments, keywords)
        return false unless keywords.empty? && Kinds::MadeVariable.keepable?(receiver)

        owner = method_of(receiver, name)&.owner
        case name
        when :nil?, :class then arguments.empty? && owner.equal?(Kernel)
        when :! then arguments.empty? && owner.equal?(BasicObject)
        when :==, :eql? then arguments.size == 1 && RUBY_EQUALITY_OWNERS.include?(owner)
        when :=== then arguments.size == 1 && owner.equal?(Kernel)
        when :!= then arguments.size == 1 && owner.equal?(BasicObject)
        when :is_a?, :kind_of?, :instance_of? then arguments.size == 1 && arguments.first.is_a?(Module) && owner.equal?(Kernel)
        else false
        end
      end

      # The answer to +name+ asked of +object+, a part setup made (#setup_object_call?).
      def setup_object_call(node, object, name, arguments)
        case name
        when :nil?, :! then false
        when :is_a?, :kind_of? then arguments.first === object # rubocop:disable Style/CaseEquality -- Ruby's own test of a class
        when :instance_of? then object.class.equal?(arguments.first)
        when :class then object.class
        when :!= then !truth(apply(node, object, :==, arguments, {}))
        when :=== then member_test(node, object, arguments.first, :==)
        else
          return false if played?(arguments.first)
          return setup_object_identity(node, object, arguments.first) unless object.is_a?(Struct) || object.is_a?(Data)

          compare_members(node, object, arguments.first, name)
        end
      end

      # Is `name` on +receiver+ given +arguments+ Ruby's own `equal?` of a part setup made?
      def setup_object_identity?(receiver, name, arguments, keywords)
        name == :equal? && arguments.size == 1 && keywords.empty? && Kinds::MadeVariable.keepable?(receiver) &&
          method_of(receiver, :equal?)&.owner.equal?(BasicObject)
      end

      def refuse_identity!(node, made, name)
        refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.kind_words(made.kind)} made as the game plays, which can be one of several equal copies,")
      end

      # `==` of a Struct or Data, or +relation+ `eql?`: the same class, and each member so to the
      # other's.
      def compare_members(node, made, other, relation = :==)
        # Only against another object does the answer turn on the class.
        [made, other].each { |each| note_class_asked(node, each, "`#{relation}`") } if made?(other) || other.is_a?(Struct)
        kind = made_kind(made)
        return false unless made_kind(other).equal?(kind) && (made?(other) || other.is_a?(Struct) || other.is_a?(Data))
        return true if made.equal?(other)

        outside = @comparing || 0
        if can_hold_own_class?(node, made) || can_hold_own_class?(node, other) || outside >= Methods::MOST_CALLS_DEEP
          refuse_not_built!(node, "`#{relation}` of two #{kind} objects that can hold others of their own class")
        end
        begin
          @comparing = outside + 1
          members_test(node, kind.members, true) do |member|
            member_test(node, field(node, made, member), field(node, other, member), relation)
          end
        ensure
          @comparing = outside
        end
      end

      # Do all of +members+ hold the test the block gives for each, and +so_far+ the ones before them?
      # Ruby asks each only where those before it held.
      def members_test(node, members, so_far, &block)
        member, *rest = members
        return so_far if member.nil? || so_far.equal?(false)

        answered = nil
        all = test_where(node, so_far, false) do |in_branch|
          answered = in_branch
          in_branch ? members_test(node, members, true, &block) : yield(member)
        end
        answered ? all : members_test(node, rest, all, &block)
      end

      # What the block gives where +test+ holds, and +otherwise+, true or false, where it does not. The
      # block is asked on every path where it records nothing, which nothing can tell, and
      # otherwise again, handed true, on the side of a branch the game takes. So is one that reads a
      # list, where +slot_tested+: +test+ says whether the place it reads there is one at all.
      def test_where(node, test, otherwise, slot_tested: false, by_branch: false)
        return test ? truth(yield(false)) : otherwise unless test.is_a?(DSL::Condition)

        mark = @builder.undo_mark
        begin
          answer = @builder.asking_open { truth(yield(false)) }
          unless @builder.recorded_since?(mark.statements) || (slot_tested && reads_list?(answer))
            return otherwise ? either_test(!test, answer) : both_tests(test, answer)
          end
        rescue Stopped
          nil # it stops the game, where the test holds alone
        end
        @builder.undo_to(mark)
        leave_test_of_branch if by_branch
        truth(played_branch(node, test, [], wanted: true, answer_name: :test_answer) { |holds| holds ? truth(yield(true)) : otherwise })
      end

      # Does working +test+ out read an item of a list? With a block, only a read the block is true
      # of, and +test+ may be a number the game works out as well as a test.
      def reads_list?(test)
        unless block_given?
          return test.is_a?(DSL::Condition) && test.node.walk.any? { |part| part.kind == :list_get }
        end

        test.respond_to?(:node) && test.node.walk.any? { |part| part.kind == :list_get && yield(part) }
      end

      # Does working +given+ out read an item of a list that the build does not know is inside the
      # list? A joined test works its right side out whenever its left is false, and an item read
      # past a list's end stops the game, where Ruby skips the right side once the left has decided.
      def reads_list_item_not_known_inside?(given) = reads_list?(given) { |read| !list_item_known_inside?(read) }

      # Is +read+, a read of a list's item, at a place the build knows is inside the list: a number
      # written in the program that is below the list's capacity, or a pool's field read at a slot
      # of that pool (the thing a walk is on), which is always inside its field's list?
      def list_item_known_inside?(read)
        return true if pool_field_at_own_slot?(read) || room_field_at_slot_copy?(read)

        made = @builder.declared_list_node(read.name)
        read.index.kind == :int && !made.nil? && read.index.value.between?(0, made.capacity - 1)
      end

      # Is +read+ a read of a field of an object room, at a copy of one of that room's slots
      # (#slot_copies)? Every slot of a room is inside its field lists, and a thing the round takes
      # out of an Array leaves the slot a copy holds as it was, so removing items cannot put the
      # read past a list's end.
      def room_field_at_slot_copy?(read)
        return false unless read.index.kind == :var_ref

        room = slot_copies[read.index.name]
        !room.nil? && room.list?(read.name)
      end

      # Is +read+ a read of a pool's field, at a variable that only ever holds a slot of that pool?
      def pool_field_at_own_slot?(read)
        kind, parts = Messages::MadeNames.read(read.name)
        return false unless kind == :pool_field && read.index.kind == :var_ref

        DSL::Pool.holds_only_slots?(read.index.name) && DSL::Pool.walked_by(read.index.name) == parts[:pool]
      end

      # Is +one+, a member of a Struct or Data, `==` (or +relation+ `eql?`) to +other+, the other's, as
      # Ruby's Struct asks: the one object, or equal by the member's own method? Ruby's own `===` asks
      # the same of the object it is called on.
      def member_test(node, one, other, relation)
        return truth(compare_of_sprites(one, :==, other)) if sprites_compared?(one, :==, [other], {})
        return true if one.equal?(other) && !played?(one) && !made?(one)

        answer = choice_member_test(node, one, other, relation)
        return answer unless answer.equal?(ArrayCalls::NOT_ANSWERED)
        if own_equality_or_nil?(one, relation) || (own_equality_or_nil?(other, relation) && made_or_setup?(one))
          return test_where(node, opposite_test(same_object_or_nil(node, one, other)), true) { apply(node, one, relation, [other], {}) }
        end
        unless made_or_setup?(one)
          refuse_not_built!(node, "`eql?` of a member that may be nil") if relation == :eql? && [one, other].any? { |each| or_nil?(each) }
          # A whole number is never `eql?` to a fraction, and any two others are as they are `==`.
          return false if relation == :eql? && Kinds.of(one) != Kinds.of(other)

          return truth(apply(node, one, :==, [other], {}))
        end
        return truth(apply(node, one, relation, [other], {})) unless own_equality?(one, relation)

        same = one.equal?(other) || (made_kind(one).equal?(made_kind(other)) && same_object(node, one, other))
        test_where(node, !same, true) { apply(node, one, relation, [other], {}) }
      end

      def made_or_setup?(value) = made?(value) || Kinds::MadeVariable.keepable?(value)

      def opposite_test(test) = test.is_a?(DSL::Condition) ? opposite(test) : !test

      # Are +one+ and +other+, at least one of which may be nil, one object of a room, or both nil? A test
      # the game makes of the numbers of their slots, nil's being none.
      def same_object_or_nil(node, one, other)
        one, other = [one, other].map { |each| room_object?(each) ? slot_of_setup_object(each, node) : each }
        return nil_test(one) if other.nil?
        return nil_test(other) if one.nil?

        kept = [one, other].find { |each| or_nil?(each) && each.made }
        raise NeedsRoom.new(kept.made.kind, @builder) if kept

        return false unless [one, other].all? { |each| or_nil?(each) || (made?(each) && each.in_room?) } && one.room.equal?(other.room)

        numbers = [one, other].map { |each| or_nil?(each) ? each.handle : each.slot_number }
        apply(node, numbers.first, :==, [numbers.last], {})
      end

      # May +value+ be nil, or an object of a class whose +relation+ the game wrote? Ruby asks an object
      # whether it is the other one before it asks that.
      def own_equality_or_nil?(value, relation)
        or_nil?(value) && value.choice.nil? && value.object_kinds.any? { |kind| !RUBY_EQUALITY_OWNERS.include?(kind.instance_method(relation).owner) }
      end

      # Is +object+, made or setup's, of a class whose +relation+, `==` or `eql?`, the game wrote?
      def own_equality?(object, relation) = !RUBY_EQUALITY_OWNERS.include?(method_of(object, relation).owner)

      # Are +one+ and +other+, objects of one class, made or setup's, one object? Two of which one is
      # kept by value need a room to say.
      def same_object(node, one, other)
        return setup_object_identity(node, one, other) unless made?(one)

        same_object_or_refuse!(node, one, :equal?, other)
      end

      # Can +made+, a Struct or Data in a room, hold another of its class, in a member or in what a
      # member holds? Ruby compares such objects to any depth, which the walk, written out, has not.
      def can_hold_own_class?(node, made)
        made = slot_of_setup_object(made, node) if room_object?(made)
        return false unless made?(made) && made.in_room?

        found = []
        queue = [made.room]
        until queue.empty?
          room = queue.shift
          room.held_rooms_by_field.values.flatten.each do |held|
            return true if held.equal?(made.room)

            queue << held unless found.include?(held) || !found.push(held)
          end
        end
        false
      end

      # +name+ on +receiver+, given a made object among +arguments+ or +keywords+: a method of the
      # game's own walked, a field written, or `==` of a setup Struct or Data. Anything else would
      # hand the object to code the walk cannot follow.
      def made_argument_call(node, receiver, name, arguments, keywords)
        given = [*arguments, *keywords.values].find { |each| holds_made?(each) }
        unless receiver.is_a?(Kinds::State) || receiver.is_a?(Walk::PlayedArray) || played?(receiver)
          # The receiver's own method first, a game's `!=` or `==` among them; Ruby's own after.
          answer = part_call(node, receiver, name, arguments, keywords)
          return answer unless answer.equal?(Methods::NOT_A_PART)

          owner = method_of(receiver, name)&.owner
          if arguments.size == 1 && keywords.empty?
            # BasicObject's `!=` and Kernel's `===` are the receiver's `==`, which may be the game's.
            return !truth(apply(node, receiver, :==, arguments, {})) if name == :!= && owner.equal?(BasicObject)
            return member_test(node, receiver, arguments.first, :==) if name == :=== && owner.equal?(Kernel)
            return compare_members(node, given, receiver) if name == :== && made?(given) && given.members? && [Struct, Data].include?(owner)
          end
        end

        refuse_not_built!(node, "#{Kinds::Variable.kind_words(made_in(given).kind).sub(/\Aa/, "A")} made as the game plays, handed to `#{name}`,")
      end

      # The slot of a room (Kinds::Made#roomed?) +value+ is or holds in a field at any depth, or nil.
      def roomed_in(value)
        return value.held(@builder) if or_nil?(value) && value.room
        return choice_of(value).members.find(&:room) if choice_of(value)
        return nil unless made?(value)
        return value if value.roomed? || value.in_room?
        return nil if value.placed?

        value.fields.each_key.lazy.filter_map { |name| roomed_in(value.value_of(name)) }.first
      end

      # The made object +value+ holds (#holds_made?).
      def made_in(value)
        case value
        when Kinds::Made then value
        when Array then made_in(value.find { |item| holds_made?(item) })
        when Walk::PlayedArray then made_in(value.items)
        end
      end

      # --- fields of a made object ---

      def made_field(node, made, name)
        if made.placed?
          variable = made.fields[name] or refuse_new_field!(node, made, name, read: true)
          return variable.read
        end
        made.fields.key?(name) ? settled(made.value_of(name), node) : nil
      end

      def write_made_field(node, made, name, given)
        if made.placed?
          refuse_routine_change_outside!(node, made) if @builder.walking_unpacking_routine? && !made.made_by_walk?
          variable = made.fields[name] || made_late_field(node, made, name, given)
          variable = made.fields[name] = ordinary_field_from(node, name, variable) if piece_field_changed?(variable, given)
          answer = assigned(variable.write(given, place(node)), given)
          # A field in a room is read from its list, a number worked out that the line's answer
          # may leave unused, as an assignment's answer often is.
          unused_until_asked(answer.is_a?(Kinds::State) ? answer.handle : answer) if made.in_room?
          return answer
        end
        unless made.building?
          # Every site the object may be from: which one it is, only the game knows.
          unchanged = made.sites.reject { |site| @builder.changing_site?(site) }
          raise ChangedAfterMade.new(unchanged, @builder) unless unchanged.empty?
          # An object setup made, which a place keeps by value: its class needs a room.
          raise NeedsRoom.new(made.kind, @builder) if made.sites.empty? && !@builder.room_class?(made.kind)

          refuse_not_built!(node, "A change to a field of #{Kinds::Variable.kind_words(made.kind)} made as the game plays, after it is made,")
        end

        Kinds::MadeVariable.refuse_building!(given, place(node)) if made?(given) && given.building?
        refuse_not_built!(node, "An object made as the game plays that holds an Array made in per-frame code that the game changes") if made_here_array?(given)
        # A field is a value the walk holds, never a variable, so a write the game makes on some
        # passes or rounds alone, inside a played test or loop, would be taken as made on all.
        unless @builder.statement_mark.container.equal?(made.built_in)
          refuse_not_built!(node, "A field set by the `initialize` of #{Kinds::Variable.kind_words(made.kind)} under a test or in a loop the game makes")
        end
        unused_until_asked(given)
        made.fields[name] = taken(given).tap { |held| Kinds::Made.escape_field_value!(held) }
        given
      end

      # Is +variable+ a field holding the piece number that +given+ is a different number for?
      def piece_field_changed?(variable, given) = variable.is_a?(Kinds::FixedField) && variable.number? && !given.equal?(variable.read)

      def ordinary_field_from(node, name, fixed)
        Kinds::Variable.made(@builder, Kinds::MadeVariable.field_label(:made, name), fixed.read, place(node))
      end

      # A change a part of an unpacking makes to an object made outside it: the routine runs as a
      # program of its own, before the game, so the game would never see the change.
      def refuse_routine_change_outside!(node, object)
        kind = object.is_a?(Kinds::Made) ? object.kind : object.class
        refuse_not_built!(node, "A change in an unpacking routine to a field of #{Kinds::Variable.kind_words(kind)} the game made " \
                                "outside it, which the game would not see,")
      end

      # The variable field +name+ of +made+ is kept in, where a once keeps it, or nil.
      def made_field_variable(made, name) = made.placed? ? made.fields[name] : nil

      # The field +name+ of +made+, kept in variables, that its `initialize` did not set and the
      # line at +node+ sets first, to +given+: a variable of its own from here, or a handle held as
      # it is (Kinds::FixedField).
      #
      # Only a part an unpacking routine made sets a field late, at the top of the routine. Ruby
      # reads a field no line has set as nil, so one first set under a test or in a loop the console
      # runs would be taken as set on every pass: that is refused, and the part sets it in
      # `initialize`. An object the game made outside the routine, or a slot of a room of many,
      # keeps its fields.
      def made_late_field(node, made, name, given)
        refuse_new_field!(node, made, name) unless @builder.walking_unpacking_routine? && made.made_by_walk? && !made.in_room?
        unless @builder.statement_mark.container.equal?(made.built_in)
          refuse_not_built!(node, "`#{name}` set on #{Kinds::Variable.kind_words(made.kind)} under a test or in a loop the game " \
                                  "makes, which its `initialize` does not set,")
        end
        given = settled(given, node)
        made.fields[name] = ordinary_or_fixed_field(node, name, given)
      end

      def ordinary_or_fixed_field(node, name, given)
        return Kinds::FixedField.new(given) if fixed_field_value?(given)

        Kinds::Variable.made(@builder, Kinds::MadeVariable.field_label(:made, name), given, place(node))
      end

      # Is +value+, a field's value, held as it is by an object an unpacking routine makes: a
      # handle, an object, or the piece a part in pieces is handed (a slot asks for that very
      # number, never a copy of it)?
      def fixed_field_value?(value)
        return false unless @builder.walking_unpacking_routine?

        return true if Kinds::FixedField.holds?(value)

        held = [@builder.unpacking_piece, @builder.unpacking_release_name]
        !value.nil? && held.any? { |one| value.equal?(one) }
      end

      def refuse_new_field!(node, made, name, read: false)
        if read && @builder.walking_unpacking_routine?
          refuse_not_built!(node, "`#{name}` read on #{Kinds::Variable.kind_words(made.kind)} before a line sets it, which its " \
                                  "`initialize` does not set,")
        end
        refuse_not_built!(node, "`#{name}` set on #{Kinds::Variable.kind_words(made.kind)} made as the game plays, which its `initialize` does not set,")
      end

      # The fields of +made+, being made by the method this walk is of, read now: what the walk that
      # made it takes as its own once `initialize` returns.
      def read_made_fields!(made, node)
        made.fields.each_key { |name| made.fields[name] = carried(settled(made.fields[name], node)) }
      end

      # The fields of +made+, being made, taken by this walk as they are now (Order#taken).
      def made_fields_taken!(made)
        made.fields.each_key { |name| made.fields[name] = taken(made.fields[name]) }
      end

      # +given+, a once's answer that is a new object, kept as the one object the once gives on every
      # pass: its fields put in variables of their own, written on the pass the once runs, which
      # the game may change after. Where the once is reached at another place too (a round of a
      # loop written out), +kept+ is the object that place keeps, and this one writes the same
      # variables: whichever runs first makes the once's object. +label+ starts the names of those
      # variables, which a save can keep.
      def placed_once_answer(node, given, kept, label)
        unless given.fresh?
          refuse_not_built!(node, "A `once` made as the game plays that gives #{Kinds::Variable.kind_words(given.kind)} a local or a field holds too")
        end
        # A slot of a room held in a field is made again where its site is met on a later pass,
        # and the once's object would show the new one.
        roomed = given.fields.keys.lazy.filter_map { |name| roomed_in(made_field(node, given, name)) }.first
        if roomed
          refuse_not_built!(node, "A `once` made as the game plays that gives #{Kinds::Variable.kind_words(given.kind)} " \
                                  "holding #{Kinds::Variable.kind_words(roomed.kind)} changed after it is made")
        end
        if made?(kept) && kept.placed? && kept.kind.equal?(given.kind) && kept.fields.keys == given.fields.keys
          kept.fields.each { |name, variable| variable.write(made_field(node, given, name), place(node)) }
          return kept
        end

        fields = given.fields.keys.to_h do |name|
          field = Kinds::MadeVariable.field_label(label, name)
          [name, @builder.noting_lasting_places { Kinds::Variable.made(@builder, field, lasting_field(node, field, made_field(node, given, name)), place(node), lasting: true) }]
        end
        Kinds::Made.new(given.kind, fields, placed: true)
      end

      # +value+, a field of a `once`'s object, with the numbers of each Array in it that the game
      # works out kept in variables of their own, named after +label+. The walk holds such a number
      # in a copy of the pass's, which no save can name. An object in an object is gone through
      # the same way.
      def lasting_field(node, label, value)
        case value
        when Walk::PlayedArray
          items = value.items.map.with_index { |item, at| lasting_item(node, :"#{label}_#{at}", settled(item, node)) }
          Walk::PlayedArray.new(items: items)
        when Kinds::Made
          return value unless value.value?

          value.fields.keys.each do |name|
            held = value.fields[name]
            next unless held.is_a?(Walk::PlayedArray) || held.is_a?(Kinds::Made)

            value.fields[name] = lasting_field(node, Kinds::MadeVariable.field_label(label, name), held)
          end
          value
        else
          value
        end
      end
      private :lasting_field

      # One item of an Array in a `once`'s object: a number the game works out in a variable of
      # its own, and anything else as #lasting_field has it.
      def lasting_item(node, label, item)
        return lasting_field(node, label, item) unless item.is_a?(DSL::Value)

        @builder.noting_lasting_places { Kinds::Variable.made(@builder, label, item, place(node), lasting: true) }.read
      end
      private :lasting_item
    end
  end
end
