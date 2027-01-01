# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # An Array of a game's Structs that are `drawn_as` a picture, which setup made with `capacity:`
    # and per-frame code changes: a pool (DSL::Pool), whose things are shown as sprites at their x
    # and y, in the Array's order. Each item is a slot of the pool, and its fields are the pool's
    # lists at that slot (PoolRoom), so a change through the walk's name for it changes the thing
    # that is drawn.
    #
    # ### What it answers
    #
    # `<<`, `push` and `append` of a new object, `shift` (its answer unused), `clear`, `each`, `each_with_index`,
    # `delete_if`, `reject!` (its answer unused), `size`, `length`, `count` and `empty?`, and the walks that answer one value
    # (ArrayWalks), written out as `each`. Ruby's order is the pool's: a new thing goes after the others, and a thing
    # taken out leaves the others in their order.
    #
    # ### What stays refused
    #
    # An item kept in a place that lasts past the pass, read at a place (`drops[0]`), or added after it was kept by
    # another name: the pool's thing is its slot, which the pool gives to another thing once this one leaves.
    class DrawnArray
      attr_reader :array, :pool, :room, :written, :place, :kind

      # What to do with the values that are no thing of the Array's Struct.
      KEEP_APART = "Keep the other values in an Array of their own."

      # Refuses +array+, of +kind+'s things drawn as sprites, where setup put anything else in it: a
      # second kind would be shown with +kind+'s picture, and a number or nil is no thing to show.
      def self.refuse_other_things!(array, kind, written, place)
        other = array.reject { |item| interchangeable?(kind, item.class) }
        return if other.empty?

        item = other.first
        case item
        when Struct then refuse_second_kind!(place, written, kind, item.class)
        when nil then refuse_other_value!(place, written, kind, "nil", "To take a thing out, use `delete_if`.")
        when true, false then refuse_other_value!(place, written, kind, item.inspect)
        when Numeric then refuse_other_value!(place, written, kind, "the number #{item}", "Keep the numbers in an Array of their own.")
        else refuse_other_value!(place, written, kind, Kinds::Variable.class_words(item))
        end
      end

      # May a thing of +other+ be held in an Array of +kind+'s things, shown with its picture and
      # run with its code? Only where nothing tells the two apart: the same members, picture and
      # widths, and no method, constant or module of a class's own that the other lacks. Each may
      # have an `initialize` of its own, which runs before the thing is in the Array.
      def self.interchangeable?(kind, other)
        kind.equal?(other) || (other.is_a?(Class) && !!(other < Struct) && traits_of(kind) == traits_of(other))
      end

      # What tells the things of the Struct +kind+ from the things of another.
      def self.traits_of(kind)
        # What the library itself puts in front of a game's class is the same for each, and no
        # trait of the game's.
        below = kind.ancestors.take_while { |each| !each.equal?(Struct) } -
                [DSL::StructSettings::MadeCopy, InitializeWatch::Wrapper]
        [kind.members, DSL::StructSettings.drawing_of(kind), DSL::StructSettings.widths_of(kind),
         own_methods(kind, below), own_constants(below), below.grep_v(Class)]
      end

      # Each method that the classes and modules of +below+ give +kind+, by name, to where it is
      # written. The reader and writer that Ruby makes for each member of a Struct are not these,
      # and nor is `initialize`.
      def self.own_methods(kind, below)
        names = below.flat_map { |each| each.instance_methods(false) + each.private_instance_methods(false) }.uniq
        (names - %i[initialize initialize_copy]).each_with_object({}) do |name, found|
          next unless kind.method_defined?(name) || kind.private_method_defined?(name)

          method = kind.instance_method(name)
          next if method.source_location.nil? && kind.members.include?(name.name.delete_suffix("=").to_sym)

          found[name] = [method.owner, method.original_name]
        end
      end

      # Each constant of the classes and modules of +below+, but the two that `drawn_as` and
      # `narrow` set, which #traits_of compares by what they say.
      def self.own_constants(below)
        set_by_settings = [DSL::StructSettings::DRAWING_CONSTANT, DSL::StructSettings::WIDTHS_CONSTANT]
        below.each_with_object({}) do |each, found|
          (each.constants(false) - set_by_settings).each { |name| found[name] ||= each }
        end
      end
      private_class_method :traits_of, :own_methods, :own_constants

      # Refuses the Array +written+, of +kind+'s things drawn as sprites, that also holds things of
      # the Struct +other+. +place+ is the line to name, nil where no line of the game names it.
      def self.refuse_second_kind!(place, written, kind, other)
        refuse_mixed!(place, written, kind, Kinds::Variable.kind_words(other),
                      why: "An Array of things drawn as sprites holds one kind, and shows each with that Struct's picture.",
                      fix: "To fix this, keep each kind in an Array of its own: one for #{kind.name} things and one for " \
                           "#{other.name} things.")
      end

      # The same, where it also holds +holds+ (words for a value that has no picture); +apart+ says
      # what to do with it.
      def self.refuse_other_value!(place, written, kind, holds, apart = KEEP_APART)
        refuse_mixed!(place, written, kind, holds, why: "Each thing in such an Array is shown as a sprite, with a picture.",
                                                   fix: "To fix this, put only #{kind.name} things in it. #{apart}")
      end

      def self.refuse_mixed!(place, written, kind, holds, why:, fix:)
        what = "The Array `#{written}` of #{kind.name} things drawn as sprites, which also holds #{holds},"
        raise Refused.at(place, what, why: why, fix: fix) if place

        raise Refused.new("#{what} cannot run on the console.\n#{why}\n#{fix}")
      end
      private_class_method :refuse_mixed!

      # +array+ is setup's Array of the Struct +kind+; +capacity+ how many things it holds at most,
      # +sized_by_setup+ where the game gave none and it is the number setup put in; +name+ the
      # pool's name; +settings+ what setup gave the Array (ArraySettings::Given).
      def initialize(builder, array, kind, capacity:, sized_by_setup:, name:, written:, place:, settings:)
        @builder = builder
        @sized_by_setup = sized_by_setup
        @array = array
        @kind = kind
        @written = written
        @place = place
        @walks_open = 0
        @walks_removing = 0
        drawing = DSL::StructSettings.drawing_of(kind)
        layer = drawing[:layer]
        drawing = drawing.except(:layer)
        @room = PoolRoom.new(builder, kind, written, place)
        array.each { |item| @room.note_class(item.class) }
        fields = @room.declared_fields
        widths = DSL::StructSettings.widths_of(kind).merge(@room.tag_widths)
        made = lambda do
          builder.record_at_boot do
            # Facing left is facing right mirrored, as a pool turns it.
            drawing = drawing.merge(facing: DSL::StructSettings.turned_facing(builder, drawing[:facing])) if drawing[:facing]
            builder.note_collection_line(name, settings.line, kind: :pool) if settings.line
            builder.declare_pool(name, fields, capacity: capacity, on_full: :stop, widths: widths, fast: settings.fast,
                                               struct_fields: true, **drawing)
          end
        end
        # A block of VBlank's own, which records itself (RubyCompiler.records_itself?).
        @pool = builder.declaring_where_made(array) { layer ? builder.layer(layer) { made.call } : made.call }
        @pool.blocked_by(settings.blocked_by) if settings.blocked_by
        put_pool_in_layer(settings.layer_choice) if settings.layer_choice
        @room.pool = @pool
        @pool.keep_removed_things! if builder.compiled_places.pool_removed_rows(@pool.name)
        builder.note_pool_room(@pool.name, @room)
      end

      # Puts the things setup put in the Array in the pool, before the game starts, in the order
      # setup put them: the game shows them from its first frame, as an Array filled in
      # `initialize` does in Ruby. It is a routine of its own, built last, since what the game does
      # with the pool, such as drawing its things with other colours, changes what adding a thing
      # writes, and that is known only once the game's lines are all read. A field that is not a
      # number the pool keeps for it is refused (PoolRoom#accepted).
      def fill_from_setup
        return if @array.empty?

        things = @array.map do |item|
          @room.accepted_fields(@kind.members.to_h { |member| [member, item[member]] }, @place)
        end
        routine = @pool.part_name(:setup_fill)
        @builder.func(routine) { things.each { |values| @pool.spawn_with(values, during_walk: false) } }
        @builder.build_last(routine)
        @builder.call_routine_at_boot(routine)
      end

      # Is a walk of it being built?
      def walking? = @walks_open.positive?

      # Is a walk of it that takes things out (delete_if, reject!) being built?
      def removing_walk? = @walks_removing.positive?

      # Runs the block, a walk of it; +removing+ where the walk takes things out as it goes.
      def walking(removing: false)
        @walks_open += 1
        @walks_removing += 1 if removing
        yield
      ensure
        @walks_open -= 1
        @walks_removing -= 1 if removing
      end

      # The thing in slot +slot+.
      def thing(slot) = Kinds::Made.in_room(@room, slot)

      # How many things it holds, as the game keeps the number.
      def size = @pool.count

      def note_sized! = nil

      # Is its size the number of things setup put in it, with no `capacity:`?
      def sized_by_setup? = @sized_by_setup
      def guessed? = false
      def list_names = []

      # What a save record keeps for the Array: its pool, which a record keeps whole.
      def kept_lists = @pool

      # As an error names it.
      def inspect = "the Array `#{@written}` of things drawn as sprites"

      private

      # The pool is in the layer +choice+ (ArraySettings::LayerChoice) from the start of the game.
      def put_pool_in_layer(choice)
        @builder.record_at_boot { @pool.put_in_layer(choice.which, showing: choice.showing) }
      end

      def refuse!(what) = raise(Refused.not_built_yet(@place, what))
    end

    # The fields of the things of an Array drawn as sprites (DrawnArray): each a list of its pool, read and written at
    # a thing's slot. A thing is a slot of it, as an object is a slot of an ObjectRoom, for the lines of one pass.
    class PoolRoom
      attr_reader :kind
      attr_accessor :pool

      # The fields the builds before found hold fractions are kept as fractions
      # (Places::DrawnFractionKey), and those found to hold whole numbers beside fractions keep each
      # as given, with a byte beside it (Places::DrawnMixedFractionKey).
      def initialize(builder, kind, written, place)
        @builder = builder
        @kind = kind
        @written = written
        @place = place
        @classes = [kind]
        @class_asked = nil
        @fractions = builder.compiled_places.drawn_fractions(RubyCompiler.class_name(kind))
        @mixed = builder.compiled_places.drawn_mixed_fractions(RubyCompiler.class_name(kind))
        @holders = []
        @holder_count = 0
        @removed_room = nil
      end

      # The classes whose things the Array holds: +kind+, and any that nothing tells apart from it
      # (DrawnArray.interchangeable?).
      attr_reader :classes

      # A thing of the class +held+ is in the Array, from setup or added as the game plays.
      def note_class(held)
        @classes |= [held]
        refuse_class_question!
      end

      # The line at +place+ asks a thing of the Array its class, with +asked+, such as "`is_a?`".
      def note_class_question(asked, place)
        @class_asked ||= [asked, place]
        refuse_class_question!
      end

      # Refuses a line that asks a thing its class where the Array holds two: the pool keeps each
      # thing's fields, and not its class. Asked whichever comes first in the walk, the line or the
      # second class.
      private def refuse_class_question!
        return if @classes.size < 2 || @class_asked.nil?

        asked, place = @class_asked
        first, second = @classes
        raise Refused.at(place, "A line that asks the class of a thing, with #{asked}, in the Array `#{@written}`, " \
                                "which holds #{first.name} things and #{second.name} things,",
                         why: "The console keeps the fields of each thing of such an Array, and not its class.",
                         fix: "To fix this, give the Struct a field for its kind, such as `kind`, set it as you " \
                              "make each thing, and test that field.")
      end

      # The kind of number each field of the Struct holds. A field that keeps each number as given
      # is a number's, its byte beside it saying whether the number is a whole one or a fraction's
      # raw number.
      def field_kinds = @kind.members.to_h { |member| [member, @fractions.include?(member) && !mixed?(member) ? :fraction : :number] }

      # Does the field +name+ keep a whole number and a fraction each as the kind it was given
      # (Kinds::Mixed)?
      def mixed?(name) = @mixed.include?(name)

      # Is the field +name+ one a thing is drawn at (x and y) that holds whole numbers beside
      # fractions? The pool keeps it as a fraction, so the picture, the box and the moves of a thing
      # all read its whole part as they do for any fraction, and the byte beside it says which kind
      # the game gave. Like every fraction, it holds numbers from -32768 up to 32768 (16 bits of
      # whole number), which a whole number there is held to as well.
      def mixed_place?(name) = mixed?(name) && %i[x y].include?(name)

      # Does the pool's list of the field +name+ hold fractions?
      def holds_fraction?(name) = (@fractions.include?(name) && !mixed?(name)) || mixed_place?(name)

      # The pool's field that holds the byte beside the field +name+, which keeps each number as
      # given.
      def tag_field(name)
        tag = :"#{name}_kind"
        tag = :"#{tag}_" while @kind.members.include?(tag)
        tag
      end

      # The fields the pool is declared with, each with the value that says what it holds: the
      # Struct's own, and a byte beside each that keeps whole numbers and fractions as given (a
      # whole number to start with).
      def declared_fields
        own = @kind.members.to_h { |member| [member, holds_fraction?(member) ? 0.0 : 0] }
        tags = @kind.members.select { |member| mixed?(member) }.to_h { |member| [tag_field(member), Kinds::Mixed::NUMBER] }
        own.merge(tags)
      end

      # The width of the bytes beside the fields that keep each number as given.
      def tag_widths = @kind.members.select { |member| mixed?(member) }.to_h { |member| [tag_field(member), :byte] }

      # The pool's lists that hold a thing's fields: the Struct's own and the bytes beside them.
      def pool_members = @kind.members.flat_map { |member| mixed?(member) ? [member, tag_field(member)] : [member] }

      # +values+, a Hash of the Struct's fields to what a new thing is given, as the pool keeps them: what #accepted gives
      # for each, and the byte beside each field that keeps numbers as given.
      def accepted_fields(values, place)
        values.each_with_object({}) do |(name, value), kept|
          kept[name] = accepted(name, value, place)
          kept[tag_field(name)] = mixed_tag(value) if mixed?(name)
        end
      end

      # +value+, given to the field +name+ at +place+, as the field keeps it. A fraction given to a
      # field that holds whole numbers makes it one of fractions from the next build on, and this
      # build, which is thrown away, keeps 0 in its place. A whole number given to a field of
      # fractions, or a place that holds a whole number at one time and a fraction at another, makes
      # it a field that keeps each as given from the next build on. A field holds numbers, as any
      # place does, so anything that is no number is refused.
      def accepted(name, value, place)
        return mixed_number(name, value, place) if mixed?(name)

        given = Kinds.of(value)
        kept = field_kinds.fetch(name)
        return value if given == kept && !value.nil? && !Kinds::Variable.object?(value)

        if given == :fraction && kept == :number
          Messages::BuildStats.current&.note_number_given(both_kinds_key(name), place)
          @builder.compiled_places.note_found(Places::DrawnFractionKey.new(kind_name: RubyCompiler.class_name(@kind), field: name))
          return 0
        end
        if mixing_fraction?(value, given, kept)
          refuse_mixed_where_it_cannot_be!(name, place)
          both = both_kinds_key(name)
          if (stats = Messages::BuildStats.current)
            stats.note_number_given(both, place, copied: value.is_a?(Kinds::Mixed))
            stats.note_keeps_both(both)
          end
          @builder.compiled_places.note_found(both)
          return 0
        end
        held = ArrayRoom::KINDS.fetch(kept)
        raise Refused.not_built_yet(place, "A field `#{name}` of #{kind_words} drawn as a sprite that holds #{held}, then is given " \
                                           "#{Kinds::Variable::KIND_WORDS.fetch(given) { Kinds::Variable.class_words(value) }},")
      end

      # The field +name+ keeps whole numbers and fractions, each as it is given.
      private def both_kinds_key(name) = Places::DrawnMixedFractionKey.new(kind_name: RubyCompiler.class_name(@kind), field: name)

      # Is +value+, given to a field of +kept+ numbers, a whole number beside the fractions it
      # holds, or a place that holds a fraction beside a whole number?
      private def mixing_fraction?(value, given, kept)
        return true if given == :number && kept == :fraction && !value.nil? && !Kinds::Variable.object?(value)

        value.is_a?(Kinds::Mixed) && value.fraction? && !value.nilable? && !value.words? && !value.symbol?
      end

      # A field narrowed to a byte or a half cannot hold a fraction's raw number.
      private def refuse_mixed_where_it_cannot_be!(name, place)
        return unless DSL::StructSettings.widths_of(@kind).key?(name)

        raise Refused.at(place, "The field `#{name}` of #{kind_words} drawn as a sprite, given whole numbers beside fractions,",
                         why: "The field is narrowed, so it is too small for a fraction.",
                         fix: "To fix this, take `narrow #{name}:` off the Struct, or give `#{name}` one kind of number each time.")
      end

      # +value+, a whole number or a fraction or a place that holds either, as the field +name+ that
      # keeps each as given holds it: the number as given, a fraction's raw number; for a place a
      # thing is drawn at, the fraction the pool keeps it as (#mixed_place?).
      private def mixed_number(name, value, place)
        return fixed_place_number(value, place) if mixed_place?(name)
        return value.handle if value.is_a?(Kinds::Mixed) && value.fraction? && !value.nilable? && !value.words? && !value.symbol?
        return DSL::Fraction.scale(value, DSL::Fraction::DEFAULT_BITS) if value.is_a?(Float)

        if value.is_a?(DSL::Value) && value.fraction?
          unless value.fraction_bits == DSL::Fraction::DEFAULT_BITS
            raise Refused.not_built_yet(place, "A fraction of #{value.fraction_bits} bits beside a whole number in one place,")
          end

          return DSL::Value.new(@builder, value.node)
        end
        return value if Kinds.of(value) == :number && !value.nil? && !Kinds::Variable.object?(value)

        raise Refused.not_built_yet(place, "A field `#{name}` of #{kind_words} drawn as a sprite that holds whole numbers and fractions, then is given " \
                                           "#{Kinds::Variable::KIND_WORDS.fetch(Kinds.of(value)) { Kinds::Variable.class_words(value) }},")
      end

      # +value+, a whole number or a fraction or a place that holds either, as a fraction of the pool's own
      # number of bits, which is what the list of a place a thing is drawn at holds.
      private def fixed_place_number(value, place)
        bits = DSL::Fraction::DEFAULT_BITS
        if value.is_a?(Kinds::Mixed) && value.fraction? && !value.nilable? && !value.words? && !value.symbol?
          return fixed_from_mixed(value, bits)
        end
        return value if value.is_a?(Float) || value.is_a?(Integer)

        if value.is_a?(DSL::Value) && value.fraction?
          return value if value.fraction_bits == bits

          raise Refused.not_built_yet(place, "A fraction of #{value.fraction_bits} bits beside a whole number in one place,")
        end
        return whole_as_fixed(value, bits) if Kinds.of(value) == :number && !value.nil? && !Kinds::Variable.object?(value)

        raise Refused.not_built_yet(place, "A field of #{kind_words} drawn as a sprite that holds whole numbers and fractions, then is given " \
                                           "#{Kinds::Variable::KIND_WORDS.fetch(Kinds.of(value)) { Kinds::Variable.class_words(value) }},")
      end

      # The whole number +value+ as the fraction of +bits+ bits that has its value.
      private def whole_as_fixed(value, bits)
        DSL::Value.new(@builder, IR::Build.binop(:*, DSL::Value.node_for(value), IR::Build.int(1 << bits)), fraction_bits: bits)
      end

      # +mixed+, a place that holds a whole number or a fraction's raw number as its byte says, as a fraction.
      private def fixed_from_mixed(mixed, bits)
        fixed = @builder.hidden_variable(:drawn_place, like: 0.0)
        (mixed.tag == Kinds::Mixed::FRACTION).record_branch do
          fixed.write_value(DSL::Value.new(@builder, mixed.handle.node, fraction_bits: bits))
        end
        (mixed.tag != Kinds::Mixed::FRACTION).record_branch { fixed.write_value(whole_as_fixed(mixed.handle, bits)) }
        fixed
      end

      # The byte beside a field that keeps each number as given, for +value+ written into it.
      private def mixed_tag(value)
        return value.tag if value.is_a?(Kinds::Mixed)

        Kinds::Variable.fraction_value?(value) ? Kinds::Mixed::FRACTION : Kinds::Mixed::NUMBER
      end

      def kind_words = Kinds::Variable.kind_words(@kind)
      def or_nil?(_name) = false
      def holds_objects? = false
      def held_rooms_by_field = {}
      def list?(_name) = false

      # What field +name+ of the thing in slot +slot+ holds, read now.
      def read(name, slot)
        return read_mixed(name, slot) if mixed?(name)

        held = held_by(slot) or return @pool.field_ref_at_node(name, DSL::Value.node_for(slot))

        kept_field_read(held, name, slot)
      end

      # +value+, a number, written into field +name+ of the thing in slot +slot+.
      def write(name, slot, value, place, new: false) # rubocop:disable Lint/UnusedMethodArgument -- ObjectRoom#write's words
        given = accepted(name, value, place)
        tag = mixed?(name) ? mixed_tag(value) : nil
        slot = stepped(:slot, slot) if tag
        held = held_by(slot) or return store_field(name, slot, given, tag)

        kept_field_write(held, name, slot, given, tag)
      end

      # The number +given+ and, beside a field that keeps each number as given, the byte +tag+,
      # stored in the pool's lists.
      private def store_field(name, slot, given, tag)
        node = DSL::Value.node_for(slot)
        @pool.field_ref_at_node(tag_field(name), node).write_value(tag) if tag
        @pool.field_ref_at_node(name, node).write_value(given)
      end

      # What the field +name+, which keeps each number as given, holds in slot +slot+: a place that
      # holds a whole number or a fraction (or true or false, where one was given), as the game made
      # it.
      private def read_mixed(name, slot)
        slot = stepped(:slot, slot)
        number, tag = held_by(slot) ? kept_mixed_read(held_by(slot), name, slot) : mixed_lists_read(name, slot)
        number = number_of_fixed(number, tag) if mixed_place?(name)
        number.discard!
        tag.discard!
        Kinds::Mixed.new(@builder, number, tag, fraction: true)
      end

      private def mixed_lists_read(name, slot)
        node = DSL::Value.node_for(slot)
        [@pool.field_ref_at_node(name, node), @pool.field_ref_at_node(tag_field(name), node)]
      end

      # +fixed+, what the pool keeps of a place a thing is drawn at, as the number the game gave: the
      # whole number a whole one was kept as, or the fraction's raw number, as the byte +tag+ says.
      private def number_of_fixed(fixed, tag)
        number = @builder.hidden_variable(:drawn_place_number)
        (tag == Kinds::Mixed::FRACTION).record_branch { number.write_value(DSL::Value.new(@builder, fixed.node)) }
        (tag != Kinds::Mixed::FRACTION).record_branch do
          number.write_value(DSL::Value.new(@builder, IR::Build.shift_right(fixed.node, DSL::Fraction::DEFAULT_BITS)))
        end
        number
      end

      # +number+, a slot's number read more than once, kept in a variable where it is worked out.
      def stepped(role, number)
        return number unless number.is_a?(DSL::Value) && !number.handle?

        @builder.object_step_variable(role).tap { |kept| kept.write_value(number) }
      end

      # ### A thing kept past the pass
      #
      # A place that lasts past the pass keeps the number of one thing's slot. While nothing is
      # taken out of the Array the slot is the thing's for good. Ruby keeps a thing that left, with
      # its fields, while the pool gives its slot to the next thing added. Where the game does both,
      # the pool copies the fields of a thing, once, into a small room of removed things as the
      # thing is taken out (#hold_copy_of_removed), and every place that held its slot is pointed
      # at the copy, by a number past the last slot (the capacity, and the copy's place in the
      # room). The places that held one thing then share one copy, as Ruby's one object. Reads and
      # writes of a place go to the copy (#kept_field_read, #kept_field_write). The room has as
      # many copies as there are places that keep a thing, so one is always free for a thing that
      # leaves: a copy is free once no place points at it. The copy is made by the routine that
      # takes a thing out, built last (DSL::Pool#keep_removed_things!), from the next build on
      # (Places::PoolKeepsRemovedKey).
      #
      # A place is given a thing: from now on it may hold one.
      def note_held_past_pass
        @holder_count += 1
        note_kept_and_removed if @removed_at
      end

      # A line takes things out of the Array, at +place+.
      def note_removal(place)
        @removed_at ||= place
        note_kept_and_removed if @holder_count.positive?
      end

      # Is the pool built to copy a thing as it is taken out, for the places that keep one?
      def keeps_removed? = @pool.keeps_removed?

      # The list that keeps the field +member+ of a thing taken out, or nil where none is copied,
      # for a test that reads by name a thing a place keeps (KeptNames).
      def removed_list_name(member) = @removed_room&.fetch(member)&.name

      # The game keeps a thing and takes things out of the Array: the game is built again with the
      # pool copying them.
      def note_kept_and_removed
        known = @builder.compiled_places.pool_removed_rows(@pool.name)
        return if known && known >= @holder_count

        @builder.compiled_places.note_pool_keeps_removed(@pool.name, @holder_count)
      end

      # Gives the place +handle+, a variable that holds a slot, a copy of the fields of its thing
      # for when the thing is taken out of the Array.
      def hold_copy_of_removed(handle)
        make_removed_room if @removed_room.nil?
        @holders << handle
      end

      # The room of removed things: a list for each field, as many items as the build before found
      # places that keep a thing, holding the fields as the pool's own lists do (a fraction as the
      # number it is kept as). A hidden variable holds the room's number for the thing being taken
      # out. The pool asks for the statements that fill it when the routine that takes a thing out
      # is built, after the game's lines have said which places keep a thing.
      private def make_removed_room
        rows = @builder.compiled_places.pool_removed_rows(@pool.name)
        @removed_room = pool_members.to_h do |member|
          fraction = holds_fraction?(member)
          list = nil
          @builder.record_at_boot do
            list = @builder.declare_list(@pool.part_name(:"gone_#{member}"), capacity: rows, holds: (0.0 if fraction),
                                                                          fast: @pool.fast, full_of: fraction ? 0.0 : 0)
          end
          [member, list]
        end
        @moved_to = @builder.hidden_variable(:moved_to)
        @pool.before_removal(-> { removal_statements(rows) })
      end

      # What takes a thing's fields out of its slot before the slot is given to another: where a
      # place holds the slot being taken out, the fields go once into a room of the removed things
      # that no place points at, and every place that held the slot points at it.
      private def removal_statements(rows)
        build = IR::Build
        unlink = build.var_ref(@pool.unlink_var)
        capacity = @pool.capacity
        moved = -> { build.var_ref(@moved_to.name) }
        free = lambda do |row|
          @holders.map { |held| build.binop(:!=, build.var_ref(held.name), build.int(capacity + row)) }.reduce { |all, one| build.binop(:and, all, one) }
        end
        choose = Array.new(rows) { |row| build.if_(build.binop(:and, build.binop(:==, moved.call, build.int(-1)), free.call(row)), build.set(@moved_to.name, build.int(capacity + row))) }
        copy = pool_members.map do |member|
          build.list_set(@removed_room.fetch(member).name, build.binop(:-, moved.call, build.int(capacity)), build.list_get(@pool.field_list(member), unlink))
        end
        point = @holders.map do |held|
          build.if_(build.binop(:==, build.var_ref(held.name), unlink),
                    build.if_(build.binop(:==, moved.call, build.int(-1)), *choose, *copy),
                    build.set(held.name, moved.call))
        end
        [build.set(@moved_to.name, build.int(-1)), *point]
      end

      # Is +slot+ the variable of a place that keeps a thing, in a pool that copies the things taken
      # out?
      private def held_by(slot)
        return nil unless slot.is_a?(DSL::Value) && slot.handle?

        @removed_room if @holders.any? { |held| held.name == slot.name }
      end

      # Field +name+ of the thing the place +slot+ holds: its copy where the thing was taken out,
      # and the pool's list where it was not.
      private def kept_field_read(room, name, slot)
        answer = @builder.hidden_variable(:kept_field, like: (0.0 if holds_fraction?(name)))
        (slot >= @pool.capacity).record_branch { answer.write_value(room.fetch(name)[slot - @pool.capacity]) }
        (slot < @pool.capacity).record_branch { answer.write_value(@pool.field_ref_at_node(name, DSL::Value.node_for(slot))) }
        answer
      end

      # The number and the byte beside it of the field +name+, which keeps each number as given, of
      # the thing the place
      # +slot+ holds: each as #kept_field_read has it.
      private def kept_mixed_read(room, name, slot)
        [name, tag_field(name)].map { |field| kept_field_read(room, field, slot) }
      end

      private def kept_field_write(room, name, slot, given, tag = nil)
        {name => given, tag_field(name) => tag}.compact.each do |field, written|
          (slot >= @pool.capacity).record_branch { room.fetch(field)[slot - @pool.capacity] = written }
          (slot < @pool.capacity).record_branch { @pool.field_ref_at_node(field, DSL::Value.node_for(slot)).write_value(written) }
        end
        given
      end

      # A thing kept by a place that lasts past the pass, in a choice among objects: refused.
      def hold!(_slot, by:) = refuse_kept!
      def let_go!(_slot) = refuse_kept!

      # Asked by a place that may be given one of its things (Kinds::NilVariable), which would keep it past the pass.
      def refuse_kept!
        raise Refused.not_built_yet(@place, "#{kind_words.sub(/\Aa/, 'A')} of an Array drawn as sprites, kept in a place that lasts past the pass,")
      end
    end

    # What per-frame code asks of an Array drawn as sprites (DrawnArray), mixed into Walk.
    module DrawnArrayCalls
      # The walks given a block it answers.
      WALKS = %i[each reverse_each each_with_index delete_if reject!].freeze

      private

      # +name+ asked of +array+, given +arguments+, with no block.
      def drawn_array_call(node, array, name, arguments, keywords)
        return drawn_put_in_layer(node, array, arguments, keywords) if name == :put_in_layer

        refuse_not_built!(node, "`#{name}` on #{drawn_words(array)}, given keywords,") unless keywords.empty?
        note_moving(node, array, name) if MOVING.include?(name)
        case [name, *arguments]
        in [:<< | :push | :append, value] then add_drawn(node, array, value)
        in [:shift] then shift_drawn(node, array)
        in [:clear]
          refuse_in_own_walk!(node, array, name)
          array.room.note_removal(place(node))
          walk_pool_each(node, array.pool) { |instance| instance.remove }
          array
        in [:size | :length | :count] then array.size
        in [:empty?] then array.size == 0 # rubocop:disable Style/NumericPredicate -- the game's test
        in [:nil? | :!] | [:== | :eql? | :===, nil] then false
        in [:!=, nil] then true
        in [:class] then Array
        in [:itself] then array
        else refuse_not_built!(node, "`#{name}` on #{drawn_words(array)}")
        end
      end

      # The oldest thing of +array+ taken out, or none where it is empty. The thing's slot is free
      # from here on, so its fields cannot be read: a line may only test whether there was one.
      def shift_drawn(node, array)
        refuse_not_built!(node, "The answer of `shift` on #{drawn_words(array)}") unless unused?(node) || only_tested?(node)
        taken = unused?(node) ? nil : @builder.hidden_variable(:taken_slot)
        array.pool.remove_oldest(during_walk: array.walking? || @builder.building_callable_routine?, taken: taken)
        taken && Kinds::OrNil.new(:object, taken, room: array.room)
      end

      def drawn_words(array) = array.inspect

      # `put_in_layer` on +array+: every thing of it in the layer given, or the one of a list of them `showing:` picks,
      # as a pool's things are (DSL::Pool#put_in_layer). Gives the Array.
      def drawn_put_in_layer(node, array, arguments, keywords)
        unless arguments.one? && (keywords.keys - [:showing]).empty?
          refuse_not_built!(node, "`put_in_layer` on #{drawn_words(array)}, given other than a layer and `showing:`,")
        end

        showing = keywords.key?(:showing) ? settled(keywords[:showing], node) : nil
        array.pool.put_in_layer(settled(arguments.first, node), showing: showing)
        array
      end

      # The changes that move the things a walk of the Array has to go: refused inside its own walk.
      MOVING = %i[<< push append shift delete_if reject!].freeze

      # Ruby's walk goes by place and asks the size each round, so it walks a thing added during it and passes over the
      # one after a thing shifted out. The pool's walk reaches a thing added during it the same way (Pool#each,
      # `reach_pushed:`). A thing taken out, inside a walk of the same Array, is refused rather than answered otherwise,
      # and so is an add inside a walk that takes things out.
      def note_moving(node, array, name)
        refuse_in_own_walk!(node, array, name)
        array.room.note_removal(place(node)) unless ADDS.include?(name)
        # A routine that moves it is refused where a walk of it calls the routine (PerFrameVerbs#refuse_drawn_moves_in_walks!).
        @builder.note_drawn_move(array, @routine) if @routine
      end

      ADDS = %i[<< push append].freeze

      def refuse_in_own_walk!(node, array, name)
        return unless array.walking?
        return if ADDS.include?(name) && !array.removing_walk?

        raise Refused.at(place(node), "`#{name}` on #{drawn_words(array)}, inside a walk of it,",
                         why: "Ruby's walk would reach a thing moved during it, and the console's walks the things there were when it began.",
                         fix: "To fix this, make the change after the walk ends.")
      end

      # What a thing of a pool answers that its Struct has no method for (DSL::Pool::Instance): its
      # picture, its box and the screen's edges, as a pool answers them.
      THING_VERBS = %i[face draw_with overlaps? off_screen? off_left? off_right? above_top? below_bottom? left top right bottom
                       move can_move? clamp_to_screen].freeze

      # Is +name+ asked of +made+ one of a pool thing's verbs?
      def drawn_thing_verb?(made, name)
        made.is_a?(Kinds::Made) && made.in_room? && made.room.is_a?(PoolRoom) && THING_VERBS.include?(name) && !made.kind.method_defined?(name)
      end

      # +name+, one of THING_VERBS, asked of +made+, a thing of a pool, given +arguments+ and +keywords+: run as the pool's
      # verb on its slot. A thing handed to it is its slot too.
      def drawn_thing_verb(node, made, name, arguments, keywords)
        given = arguments.map { |each| pool_thing?(each) ? pool_instance_of(each) : settled(each, node) }
        answer = apply(node, pool_instance_of(made), name, given, keywords.transform_values { |each| settled(each, node) })
        answer.is_a?(DSL::Pool::Instance) ? made : answer
      end

      # The pool's verb for +thing+, a thing of a pool: its slot, as the pool answers for it.
      def pool_instance_of(thing)
        slot = DSL::Value.new(@builder, DSL::Value.node_for(thing.slot_number))
        DSL::Pool::Instance.new(thing.room.pool, slot)
      end

      # The Array's own thing where +receiver+ is a pool's handle on one, as a draw order's block
      # is given, and the game's call at +node+ asks it a +name+ the Array's Struct answers: it is
      # asked of the thing, as in a walk of the Array. Else +receiver+, which answers the pool's
      # verbs and the edges of a box; a name that neither answers is refused.
      def drawn_thing_for_method(node, receiver, name)
        return receiver unless receiver.is_a?(DSL::Pool::Instance) && written_call?(node)

        drawn = @builder.drawn_arrays_by_pool[Places.field_start(receiver, :@pool)]
        return receiver unless drawn
        return drawn.thing(receiver.index) if drawn.kind.public_method_defined?(name)

        refuse_unanswered_by_drawn!(node, drawn.kind, name) unless receiver.respond_to?(name)
        receiver
      end

      # Is +node+ a call the game wrote with its receiver? A call with none, and every call in a
      # handle's own method, which is walked too (#library_walk?), is the handle's to answer.
      private def written_call?(node) = !library_walk? && node.respond_to?(:receiver) && !node.receiver.nil?

      private def refuse_unanswered_by_drawn!(node, kind, name)
        asked = "`#{name}`, asked of #{Kinds::Variable.kind_words(kind)} in `draw_in_order`,"
        # Ruby can answer any name through a method_missing of the game's, which is not built.
        raise Refused.not_built_yet(place(node), asked) unless kind.instance_method(:method_missing).owner == BasicObject

        raise Refused.at(place(node), asked,
                         why: "#{kind.name} has no field and no public method of that name, " \
                              "so Ruby stops there with NoMethodError.",
                         fix: "To fix this, ask for a field or a public method of #{kind.name}.")
      end

      # Is +name+ on +receiver+ a sprite's or a box's `overlaps?` handed a thing of a pool (`post.overlaps?(walker)`)? Both
      # ask the four edges of what they are given, which the pool's thing answers.
      def bounds_given_thing?(receiver, name, arguments, keywords)
        name == :overlaps? && keywords.empty? && arguments.one? && receiver.is_a?(DSL::Bounds) && pool_thing?(arguments.first)
      end

      # `receiver.overlaps?(thing)`, asked of the thing's slot.
      def bounds_asked_against_thing(node, receiver, arguments) = apply(node, receiver, :overlaps?, [pool_instance_of(arguments.first)], {})

      def pool_thing?(value) = value.is_a?(Kinds::Made) && value.in_room? && value.room.is_a?(PoolRoom)

      # The line at +node+ asks +value+ its class with +asked+: refused where +value+ is a thing of
      # a drawn Array that holds two classes (PoolRoom#note_class_question).
      def note_class_asked(node, value, asked)
        value.room.note_class_question(asked, place(node)) if pool_thing?(value)
      end

      # +value+, a new object of the Array's Struct, added after the others as a new thing of the pool.
      def add_drawn(node, array, value)
        if array.sized_by_setup?
          raise Refused.at(place(node), "`<<` on the Array `#{array.written}` of things drawn as sprites, which was made with no `capacity:`,",
                           why: "The console keeps a fixed number of sprites for it, set aside before the game starts.",
                           fix: "To fix this, make it with `Array.new(capacity: 16)`, and add each thing with `<<`.")
        end
        unless value.is_a?(Kinds::Made) && value.value? && value.fresh? && DrawnArray.interchangeable?(array.kind, value.kind)
          refuse_added_beside!(node, array, value)
          refuse_not_built!(node, "#{Kinds::Variable.class_words(value).sub(/\Aa/, 'A')} added to #{drawn_words(array)}, where it is not " \
                                  "a new #{array.kind.name} made on this line,")
        end

        array.room.note_class(value.kind)
        values = array.room.accepted_fields(array.kind.members.to_h { |member| [member, settled(value.value_of(member), node)] }, place(node))
        # The pool counts the new thing before it stores its fields, and `size` may be in one.
        values = values.transform_values { |given| read_before_change(node, given, array.pool.written_by_spawn) }
        array.pool.spawn_with(values, during_walk: array.walking? || @builder.building_callable_routine?)
        array
      end

      # Refuses +value+ where it is no thing of the Struct +array+ draws: another kind, a number
      # or nil.
      def refuse_added_beside!(node, array, value)
        kind = value.is_a?(Kinds::Made) ? value.kind : nil
        return if kind && DrawnArray.interchangeable?(array.kind, kind)

        written = array.written
        DrawnArray.refuse_second_kind!(place(node), written, array.kind, kind) if kind
        holds = case value
                when nil, true, false then value.inspect
                when Numeric then "the number #{value}"
                when DSL::Value then "a number"
                else Kinds::Variable.class_words(value)
                end
        DrawnArray.refuse_other_value!(place(node), written, array.kind, holds)
      end

      # Walks `Pool#each` of +pool+ at +node+, as a game's own `each` of it is walked, and runs the
      # block for each thing, handed what `each` yields. The method's own blocks run inside the
      # walk, where its `yield` can reach the block.
      def walk_pool_each(node, pool, **settings)
        method = method_of(pool, :each)
        walk_method(node, pool, method, [], settings, block: WalkedBlock.new { |*given| yield(*given) }, inline: true)
      end

      # +name+ (WALKS) of +array+ given +block+, at +node+. `reverse_each` walks from the newest thing to the oldest.
      def drawn_walk(node, array, name, block)
        refuse_not_built!(node, "`#{name}` on #{drawn_words(array)}") unless WALKS.include?(name)
        note_moving(node, array, name) if MOVING.include?(name)
        refuse_not_built!(node, "The answer of `reject!`") if name == :reject! && !unused?(node)
        removing = %i[delete_if reject!].include?(name)
        refuse_break_in_used_walk!(node, block) unless removing
        promote_written!(node, block)
        position = name == :each_with_index ? @builder.hidden_variable(:position).tap { |at| at.write_value(0) } : nil
        array.walking(removing: removing) do
          walk_pool_each(node, array.pool, newest_first: name == :reverse_each, reach_pushed: true) do |instance|
            thing = array.thing(instance.index)
            in_played_loop(played: removing ? :drawn_removal : :drawn_walk) do
              if removing
                deleted = truth(block_answer(node, block, [thing]))
                deleted.is_a?(DSL::Condition) ? deleted.record_branch { instance.remove } : (deleted && instance.remove)
              else
                in_scope(block_locals(block, [thing, *position])) { walk_thing_body(block.body) }
              end
            end
            position&.write_increase(1)
          end
        end
        name == :reject! ? nil : array
      end

      private

      # One thing's run of +written+, the block of a walk. A `next` that is no test (#without_next)
      # leaves a loop of one round round the body, so what the walk does after each thing is still
      # done: the count of `each_with_index`, and the step on to a thing the body added. A `break`
      # beside it sets a flag, and the walk is left once the round has ended. A `break` with no such
      # `next` beside it leaves the walk where it is written.
      def walk_thing_body(written)
        body = without_next(written)
        return unless body
        return statement(body) unless jump_of_block?(body, Prism::NextNode)

        in_one_round_loop(repeat_leaves: jump_of_block?(body, Prism::BreakNode)) { statement(body) }
      end

      # Ruby gives nil from a walk left by `break`, where it gives the Array from one that ends.
      def refuse_break_in_used_walk!(node, block)
        return if unused?(node) || !block.body || !jump_of_block?(block.body, Prism::BreakNode)

        refuse_not_built!(node, "`break` in a walk of an Array drawn as sprites, whose value is used,")
      end
    end
  end
end
