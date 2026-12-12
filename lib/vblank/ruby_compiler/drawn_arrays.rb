# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # An Array of a game's Structs that are `drawn_as` a picture, which setup made with `capacity:` and per-frame code
    # changes: a pool (DSL::Pool), as the old front end keeps one (DSL::StructArray), whose things are shown as sprites
    # at their x and y, in the Array's order. Each item is a slot of the pool, and its fields are the pool's lists at
    # that slot (PoolRoom), so a change through the walk's name for it changes the thing that is drawn.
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

      # +array+ is setup's Array, given +capacity+, of the Struct +kind+; +name+ the pool's name.
      def initialize(builder, array, kind, capacity:, name:, written:, place:, blocked_by: nil)
        @builder = builder
        @array = array
        @kind = kind
        @written = written
        @place = place
        @walks_open = 0
        @walks_removing = 0
        drawing = DSL::StructSettings.drawing_of(kind)
        layer = drawing[:layer]
        drawing = drawing.except(:layer)
        @room = PoolRoom.new(builder, kind, place)
        fields = kind.members.to_h { |member| [member, @room.field_kinds.fetch(member) == :fraction ? 0.0 : 0] }
        widths = DSL::StructSettings.widths_of(kind)
        made = lambda do
          builder.record_at_boot do
            # Facing left is facing right mirrored, as the old front end's Array of Structs turns it.
            drawing = drawing.merge(facing: DSL::StructArray.turned_facing(builder, drawing[:facing])) if drawing[:facing]
            builder.declare_pool(name, fields, capacity: capacity, on_full: :stop, widths: widths, struct_fields: true, **drawing)
          end
        end
        # A block of VBlank's own, which records itself (RubyCompiler.records_itself?).
        @pool = builder.declaring_where_made(array) { layer ? builder.layer(layer) { made.call } : made.call }
        @pool.blocked_by(blocked_by) if blocked_by
        @room.pool = @pool
        @pool.keep_removed_things! if builder.compiled_places.pool_keeps_removed?(@pool.name)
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
          @kind.members.to_h { |member| [member, @room.accepted(member, item[member], @place)] }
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
      def guessed? = false
      def list_names = []

      private

      def refuse!(what) = raise(Refused.not_built_yet(@place, what))
    end

    # The fields of the things of an Array drawn as sprites (DrawnArray): each a list of its pool, read and written at
    # a thing's slot. A thing is a slot of it, as an object is a slot of an ObjectRoom, for the lines of one pass.
    class PoolRoom
      attr_reader :kind
      attr_accessor :pool

      # The fields the builds before found hold fractions are kept as fractions (Places::DrawnFractionKey).
      def initialize(builder, kind, place)
        @builder = builder
        @kind = kind
        @place = place
        @fractions = builder.compiled_places.drawn_fractions(kind.name)
        @holders = {}
      end

      def field_kinds = @kind.members.to_h { |member| [member, @fractions.include?(member) ? :fraction : :number] }

      # +value+, given to the field +name+ at +place+, as the field keeps it. A fraction given to a field that holds whole
      # numbers makes it one of fractions from the next build on, and this build, which is thrown away, keeps 0 in
      # its place. A field holds numbers of one kind, as any place does: a whole number given to one of fractions, or
      # anything that is no number, is refused.
      def accepted(name, value, place)
        given = Kinds.of(value)
        kept = field_kinds.fetch(name)
        return value if given == kept && !value.nil? && !Kinds::Variable.object?(value)

        if given == :fraction && kept == :number
          @builder.compiled_places.note_found(Places::DrawnFractionKey.new(kind_name: @kind.name, field: name))
          return 0
        end
        held = ArrayRoom::KINDS.fetch(kept)
        raise Refused.not_built_yet(place, "A field `#{name}` of #{kind_words} drawn as a sprite that holds #{held}, then is given " \
                                           "#{Kinds::Variable::KIND_WORDS.fetch(given) { Kinds::Variable.class_words(value) }},")
      end
      def kind_words = Kinds::Variable.kind_words(@kind)
      def or_nil?(_name) = false
      def holds_objects? = false
      def held_rooms_by_field = {}
      def list?(_name) = false

      # What field +name+ of the thing in slot +slot+ holds, read now.
      def read(name, slot)
        held = held_by(slot) or return @pool.field_ref_at_node(name, DSL::Value.node_for(slot))

        kept_field_read(held, name, slot)
      end

      # +value+, a number, written into field +name+ of the thing in slot +slot+.
      def write(name, slot, value, place, new: false) # rubocop:disable Lint/UnusedMethodArgument -- ObjectRoom#write's words
        given = accepted(name, value, place)
        held = held_by(slot) or return @pool.field_ref_at_node(name, DSL::Value.node_for(slot)).store!(given)

        kept_field_write(held, name, slot, given)
      end

      # +number+, a slot's number read more than once, kept in a variable where it is worked out.
      def stepped(role, number)
        return number unless number.is_a?(DSL::Value) && !number.handle?

        @builder.object_step_variable(role).tap { |kept| kept.store!(number) }
      end

      # ### A thing kept past the pass
      #
      # A place that lasts past the pass keeps the number of one thing's slot. While nothing is
      # taken out of the Array the slot is the thing's for good. Ruby keeps a thing that left, with
      # its fields, while the pool gives its slot to the next thing added. Where the game does both,
      # the pool copies the fields of a thing into the place's own variables as the thing is taken
      # out (#hold_copy_of_removed), and marks the place as holding the copy by a slot number past
      # the last (the capacity). Reads and writes of the place then go to the copy
      # (#kept_field_read, #kept_field_write). The copy is made by the routine that takes a thing
      # out, built last (DSL::Pool#keep_removed_things!), from the next build on
      # (Places::PoolKeepsRemovedKey).
      #
      # A place is given a thing: from now on it may hold one.
      def note_held_past_the_pass
        @held_past_the_pass = true
        note_kept_and_removed if @removed_at
      end

      # A line takes things out of the Array, at +place+.
      def note_removal(place)
        @removed_at ||= place
        note_kept_and_removed if @held_past_the_pass
      end

      # Is the pool built to copy a thing as it is taken out, for the places that keep one?
      def keeps_removed? = @pool.keeps_removed?

      # The game keeps a thing and takes things out of the Array: the game is built again with the
      # pool copying them.
      def note_kept_and_removed
        return if keeps_removed?

        @builder.compiled_places.note_pool_keeps_removed(@pool.name)
      end

      # Gives the place +handle+, a variable that holds a slot, a copy of the fields of its thing
      # for when the thing is taken out of the Array.
      def hold_copy_of_removed(handle)
        refuse_kept_fractions! if @fractions.any?
        copies = @kind.members.to_h { |member| [member, @builder.var(@builder.reserve_free_variable_name(:"#{handle.name}_#{member}"), 0)] }
        @holders[handle.name] = copies
        @pool.before_removal(
          IR::Build.if_(IR::Build.binop(:==, IR::Build.var_ref(handle.name), IR::Build.var_ref(@pool.unlink_var)),
                        *copies.map { |member, copy| IR::Build.set(copy.name, IR::Build.list_get(@pool.field_list(member), IR::Build.var_ref(@pool.unlink_var))) },
                        IR::Build.set(handle.name, IR::Build.int(@pool.capacity)))
        )
      end

      # The copies a place keeps (member to variable), where +slot+ is the variable of a place that
      # keeps a thing, or nil.
      private def held_by(slot)
        @holders[slot.name] if slot.is_a?(DSL::Value) && slot.handle?
      end

      # Field +name+ of the thing the place +slot+ holds: its copy where the thing was taken out,
      # and the pool's list where it was not.
      private def kept_field_read(held, name, slot)
        answer = @builder.hidden_variable(:kept_field)
        (slot == @pool.capacity).record_branch { answer.store!(held.fetch(name)) }
        (slot < @pool.capacity).record_branch { answer.store!(@pool.field_ref_at_node(name, DSL::Value.node_for(slot))) }
        answer
      end

      private def kept_field_write(held, name, slot, given)
        (slot == @pool.capacity).record_branch { held.fetch(name).store!(given) }
        (slot < @pool.capacity).record_branch { @pool.field_ref_at_node(name, DSL::Value.node_for(slot)).store!(given) }
        given
      end

      private def refuse_kept_fractions!
        raise Refused.not_built_yet(@place, "#{kind_words.sub(/\Aa/, 'A')} of an Array drawn as sprites, with fractions in its fields, kept in a place " \
                                            "that lasts past the pass, where the game takes things out of that Array,")
      end

      # A thing kept by a place that lasts past the pass, in a choice among objects: refused.
      def hold!(_slot) = refuse_kept!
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
        in [:shift]
          refuse_not_built!(node, "The answer of `shift` on #{drawn_words(array)}") unless unused?(node)
          array.pool.remove_oldest(during_walk: array.walking? || @builder.building_callable_routine?)
          nil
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

      def drawn_words(array) = "the Array `#{array.written}` of things drawn as sprites"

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

      # What a thing of a pool answers that its Struct has no method for (DSL::Pool::Instance): its picture, its box and
      # the screen's edges, as the old front end's Array of Structs answers them.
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
      def pool_instance_of(thing) = DSL::Pool::Instance.new(thing.room.pool, DSL::Value.new(@builder, DSL::Value.node_for(thing.slot_number)))

      # Is +name+ on +receiver+ a sprite's or a box's `overlaps?` handed a thing of a pool (`post.overlaps?(walker)`)? Both
      # ask the four edges of what they are given, which the pool's thing answers.
      def bounds_given_thing?(receiver, name, arguments, keywords)
        name == :overlaps? && keywords.empty? && arguments.one? && receiver.is_a?(DSL::Bounds) && pool_thing?(arguments.first)
      end

      # `receiver.overlaps?(thing)`, asked of the thing's slot.
      def bounds_asked_against_thing(node, receiver, arguments) = apply(node, receiver, :overlaps?, [pool_instance_of(arguments.first)], {})

      def pool_thing?(value) = value.is_a?(Kinds::Made) && value.in_room? && value.room.is_a?(PoolRoom)

      # +value+, a new object of the Array's Struct, added after the others as a new thing of the pool.
      def add_drawn(node, array, value)
        unless value.is_a?(Kinds::Made) && value.value? && value.fresh? && value.kind.equal?(array.kind)
          refuse_not_built!(node, "#{Kinds::Variable.class_words(value).sub(/\Aa/, 'A')} added to #{drawn_words(array)}, where it is not " \
                                  "a new #{array.kind.name} made on this line,")
        end

        values = array.kind.members.to_h do |member|
          [member, array.room.accepted(member, settled(value.value_of(member), node), place(node))]
        end
        array.pool.spawn_with(values, during_walk: array.walking? || @builder.building_callable_routine?)
        array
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
        promote_written!(node, block)
        position = name == :each_with_index ? @builder.hidden_variable(:position).tap { |at| at.store!(0) } : nil
        array.walking(removing: %i[delete_if reject!].include?(name)) do
          walk_pool_each(node, array.pool, newest_first: name == :reverse_each, reach_pushed: true) do |instance|
            thing = array.thing(instance.index)
            in_played_loop(played: :drawn_walk) do
              if %i[delete_if reject!].include?(name)
                deleted = truth(block_answer(node, block, [thing]))
                deleted.is_a?(DSL::Condition) ? deleted.record_branch { instance.remove } : (deleted && instance.remove)
              else
                in_scope(block_locals(block, [thing, *position])) { block.body && statement(block.body) }
              end
            end
            position&.increase!(1)
          end
        end
        name == :reject! ? nil : array
      end
    end
  end
end
