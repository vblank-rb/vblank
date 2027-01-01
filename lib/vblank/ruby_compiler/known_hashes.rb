# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of a Hash setup made, mixed into Walk: an item at a key, and a walk of its items.
    #
    # ### What the game changes while it plays
    #
    # Per-frame code asks a Hash only what #known_hash_call answers, a list of readers and `[]=`, and every other
    # method on a Hash is refused (Hash is no class of CoreEffects::PURE, so no other call runs while building). A
    # Hash handed to a method of the game's own is walked under the same list, and a `once` that runs while
    # building writes only a Hash it made itself (OnceAllowList). So the game changes a Hash by `[]=` alone, and
    # only the item at a key the Hash holds already: the Hash keeps its keys. The rule fails closed: a new way to
    # change a Hash is a method this list does not name, and is refused until it is added here.
    #
    # ### An item the game changes
    #
    # An item that a line writes is a variable on the console, as an object's field is (Places#write_field): the
    # Hash's path from the locals of setup and the key name it. It starts as what setup left at the key, and a line
    # that reads the key reads that variable. An Array of the Hash's keys is as setup left it, but what holds its
    # values, or one item at a key the game works out, is refused where an item of it is a variable.
    #
    # ### A key known while building
    #
    # The item costs the console nothing to find. A key, or a Hash of keys, whose class answers `hash` or
    # `eql?` in its own way is refused.
    #
    # ### A key the game works out
    #
    # A whole number, a Symbol or true or false, read from a Hash whose keys are all whole numbers,
    # Symbols, true, false or nil (#worked_out_key?). The key becomes a slot: its place among the keys of
    # its kind, or the count of them where it is none of them (#key_slot). The items at those keys are an
    # Array the game never changes, read at the slot as ArrayCalls reads one (an ArrayTable), so a missing
    # key is the Array's item past its end: nil, or the Hash's default or `fetch`'s fallback as
    # `fetch` with one gives it. Keys in a run are the key less the first; other keys are a search.
    #
    # ### A default block
    #
    # A Hash made with a block is read with `[]` alone (#default_block_call). At a key known
    # while building, a key the Hash holds gives its item, and any other runs the block as Ruby
    # on a copy. At a key the game works out, the build picks between the held item and the
    # block's value, which is walked in place of the block's store. That is right only where the
    # block is a function of the key (DefaultBlocks), so any other block, and any call that sees
    # which keys the Hash holds, is refused.
    module KnownHashes
      # The keys that Ruby finds by their value.
      VALUE_KEYS = [Symbol, Integer, String, NilClass, TrueClass, FalseClass].freeze

      # The walks of a Hash, and what a round hands its block.
      WALKS = Ractor.make_shareable({ each: :pair, each_pair: :pair, each_key: :key, each_value: :value })

      # The calls given a block that make a Hash of the pairs they keep.
      HASH_FILTERS = %i[select filter reject].freeze

      # The calls given a block that walk the Hash's pairs once each as the build goes
      # (#hash_block_walk).
      HASH_BLOCK_WALKS = [:map, :sum, :each_with_index, *HASH_FILTERS].freeze

      # The kinds of key the game works out that a Hash is read at.
      WORKED_OUT_KEYS = %i[number state flag].freeze

      # The most keys found by a test of each, one after another; more are a search of a table.
      MOST_KEYS_TESTED = 4

      # The keys of one kind in a Hash, and the items at them, in the same order.
      KeySlots = Data.define(:keys, :items)

      private

      # `{ key: item }` written at +node+: a Hash of the items as Ruby works them out, each key and
      # item in the order written. A key must be one Ruby finds by its value (VALUE_KEYS), written
      # out; a `**` of another Hash is not built. An item the game works out is refused: only a
      # place the game keeps holds a number that changes.
      def known_hash(node)
        node.elements.each_with_object({}) do |element, made|
          next splatted_into(node, element, made) if element.is_a?(Prism::AssocSplatNode)

          refuse_not_built!(element, "`#{element.slice}` in a Hash") unless element.is_a?(Prism::AssocNode)

          key = value(element.key)
          unless VALUE_KEYS.any? { |kind| key.instance_of?(kind) } || library_value_key?(key)
            refuse_not_built!(element.key, "A Hash key worked out by the game")
          end

          item = value(element.value)
          item = settled(item, element) unless routine_variable?(item)
          # The place it was read from may be given another object while the Hash is in use.
          item = copy_taken(taken(item), element) if choice_of(item)
          played_alone = played?(item) && !library_handle?(item) && !held_as_variable?(item)
          refused = item.is_a?(Kinds::Made) || (played_alone && !field_handle?(item) && !routine_variable?(item) && !choice_of(item))
          refuse_not_built!(element, "`#{node.slice}`") if refused

          made[key] = item
        end.then do |made|
          copied = made.each_value.any? { |item| held_as_variable?(item) && !field_handle?(item) }
          made_by_line(node, made, copied: copied)
        end
      end

      # `**other` written in the literal at +node+: its pairs go into +made+ as `merge` takes them.
      def splatted_into(node, element, made)
        other = element.value && value(element.value)
        note_hash_read(element, other)
        unless other.nil? || (other.instance_of?(Hash) && known_hash?(other))
          refuse_not_built!(element, "`#{element.slice}` in a Hash, of something that setup did not make as a Hash")
        end
        return if other.nil?

        refuse_gained_keys!(node, other, "A `**`")
        other.each_key { |key| made[key] = hash_item(node, other, key) }
      end

      # The kinds of value, or of one of them or nil, that a Hash made as the game plays keeps in a
      # variable of its own.
      ITEM_KINDS_KEPT = %i[number fraction flag state].freeze

      # Is +item+ one the game works out that a Hash made as the game plays keeps in a variable of
      # its own (ITEM_KINDS_KEPT)?
      def held_as_variable?(item)
        played?(item) && !library_handle?(item) && !routine_variable?(item) &&
          ITEM_KINDS_KEPT.include?(or_nil?(item) ? item.kind : Kinds.of(item))
      end

      # +hash+, what the line at +node+ made, a literal or a copy of another Hash: noted as the
      # walk's own. Where the game was found to write it, or it holds numbers the game works out
      # that change after it is made (a copy of a Hash the game changes), its items are variables
      # set here (MadeHashKey).
      def made_by_line(node, hash, copied: false, kept_by_tests: {})
        site = @builder.variable_site([:made_hash, node.location.start_offset].freeze, place(node))
        return @builder.note_hash_made_in_walk(hash, site) if @builder.outside_frame?

        note_only_built_with_tests(node, hash)
        played_items = hash.each_value.any? { |item| played?(item) }
        @places.note_found(Places::MadeHashKey.new(site: site)) if copied && (played_items || kept_by_tests.any?)
        hash = @builder.choices.line_hash(site, hash) if made_hash_kept?(site)
        @builder.note_hash_made_in_walk(hash, site)
        if made_hash_kept?(site)
          @builder.choices.loop_rounds.note_made(site)
          start_made_hash_items(node, hash, site)
          start_keys_by_tests(node, hash, kept_by_tests)
        end
        hash
      end

      # +hash+, made at +node+, holds a Symbol the game picks, or a value or nil. A game with such a
      # Hash and a nil test of a sprite that no build plays is refused here
      # (UnmadeHandles#refuse_without_tests!).
      def note_only_built_with_tests(node, hash)
        return unless hash.each_value.any? { |item| (or_nil?(item) || item.is_a?(Kinds::State)) && held_as_variable?(item) }

        @builder.unmade_handles.note_only_built_with_tests(not_built_refusal(node, "`#{node.slice}`"))
      end

      # A copy of +hash+ made at +node+: `dup`, `merge` or `select`. +others+ are Hashes whose items
      # it takes over the ones +hash+ holds, and +kept+ says which keys it holds, or nil for all.
      def hash_copy(node, hash, others: [], kept: nil, tests: {})
        [hash, *others].each { |each| refuse_gained_keys!(node, each, "A copy") }
        copy = hash.each_key.to_h { |key| [key, hash_item(node, hash, key)] }
        others.each { |other| other.each_key { |key| copy[key] = hash_item(node, other, key) } }
        copy.select! { |key, _item| kept.include?(key) } if kept
        made_by_line(node, copy, copied: true, kept_by_tests: tests)
      end

      # The Hash `merge` is given at +node+, from its arguments and keywords, or nil where one is
      # not a Hash setup made or the call has a block.
      def hashes_merged_in(node, arguments, keywords)
        given = arguments.all? { |each| each.instance_of?(Hash) && known_hash?(each) } ? [*arguments] : nil
        return nil unless given && node.block.nil?

        given.each { |each| note_hash_read(node, each) }
        keywords.empty? ? given : [*given, keywords.dup]
      end

      # Does the game write the Hash that the literal known by +site+ makes, so that its items are
      # variables?
      def made_hash_kept?(site) = @places.known?(Places::MadeHashKey.new(site: site))

      # The items of +hash+, which the literal at +node+ made, set into their variables: Ruby makes
      # the Hash again each time the line runs, so each item starts again as the literal gives it.
      # The variables are the same ones each time, named by the line.
      def start_made_hash_items(node, hash, site)
        @places.note_made_hash(hash, [made_hash_path_name(node, site)])
        items = hash.dup
        # No holder changes here (Places#holder_index): only a value the game works out is
        # replaced, by nil, 0 or false, and no such value holds a Struct.
        hash.each_key { |key| hash[key] = made_item_start(node, items.fetch(key)) }
        # An Array item is a room the literal made: it is not a variable, and a line that changes it
        # changes the room (ArrayRoom).
        items.each do |key, item|
          write_hash_item(node, hash, key, item) unless kept_as_object?(item)
        end
        note_made_hash_items_scratch(node, hash, items)
        (played_present_keys(hash) - items.keys).each { |key| start_key_absent(node, hash, key) }
        note_hash_made_in_play(node, hash, items)
      end

      # The name a Hash made at +node+ is reached by (Places#note_made_hash): its line, column and
      # the calls that reach the line, since each call of a method has a Hash of its own.
      private def made_hash_path_name(node, site)
        calls = site.last.flatten
        called = "_called_at_#{calls.join('_')}" unless calls.empty?
        :"hash_made_on_line_#{node.location.start_line}_column_#{node.location.start_column}#{called}"
      end

      # The item variables of a Hash made at +node+. Where the Hash lives no longer than the call
      # that made it, they are set again each time the line runs, so a load has nothing to put
      # back: they are scratch, as a local of the pass is, and `saves_keep_everything` passes them
      # over. Where it may live on (a field holds it, a call is handed it), they are state, and a
      # message that names one says which line made the Hash.
      def note_made_hash_items_scratch(node, hash, items)
        dies = hash_dies_with_its_call?(node)
        items.each_key do |key|
          held = items.fetch(key)
          next if kept_as_object?(held) || !@places.played_field?(hash, key)

          item = @places.write_field(hash, key, place(node))
          if dies
            item.note_set_each_pass
          elsif item.handle # An item that has held nil alone has no variable yet.
            @builder.note_made_variable_source(item.handle.name, place(node).to_s)
          end
        end
      end

      # Each call of a method that calls itself makes a Hash of its own (IR::SelfCalls). One used by
      # its call alone is kept as the call's locals are. One that may live on is not: its items are
      # noted, so that a call that still reads them after an inner call is refused.
      def note_hash_made_in_play(node, hash, items)
        added = played_present_keys(hash)
        held = items.keys.select { |key| @places.played_field?(hash, key) && !kept_as_object?(items.fetch(key)) }
        fields = [*added.map { |key| Places::HashPresent.new(key) }, *held, *added].uniq
        return if fields.empty?

        names = fields.flat_map { |field| Kinds.variable_names(@places.write_field(hash, field, place(node))) }
        return names.each { |name| @builder.note_set_each_pass(name) } if hash_dies_with_its_call?(node)

        @builder.hashes_made_in_play << IR::SelfCalls::MadeInPlay.new(
          kind: "a Hash", names: names, made_by: [@builder.statement_mark.last], emptied: true, place: place(node)
        )
      end

      # Is the Hash the literal at +node+ makes a local of its method that nothing but `[]` and
      # `[]=` reads, so that it is gone when the method returns? A Hash held by a field, a setup
      # local, a call's argument or the method's answer may live on.
      def hash_dies_with_its_call?(node)
        method = @found.node
        return false unless method.is_a?(Prism::DefNode)

        writer = parent_of(method, node)
        return false unless writer.is_a?(Prism::LocalVariableWriteNode) && writer.value.equal?(node)

        only_indexed_uses?(method, writer.name, writer, nil)
      end

      # The node of the tree under +root+ that has +target+ as a child, or nil.
      def parent_of(root, target)
        root.compact_child_nodes.each do |child|
          return root if child.equal?(target)

          found = parent_of(child, target)
          return found if found
        end
        nil
      end

      INDEX_WRITES = [Prism::IndexOperatorWriteNode, Prism::IndexOrWriteNode,
                      Prism::IndexAndWriteNode].freeze
      LOCAL_REWRITES = [Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
                        Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                        Prism::LocalVariableTargetNode].freeze

      # Is every use under +node+ of the local +name+ a `name[...]` or `name[...] = ...`, and +own+
      # its only write?
      def only_indexed_uses?(node, name, own, parent)
        case node
        when Prism::LocalVariableReadNode
          return false if node.name == name && !indexed_receiver?(parent, node)
        when *LOCAL_REWRITES
          return false if node.name == name && !node.equal?(own)
        end
        node.compact_child_nodes.all? { |child| only_indexed_uses?(child, name, own, node) }
      end

      def indexed_receiver?(parent, read)
        return false unless parent.respond_to?(:receiver) && parent.receiver.equal?(read)

        return true if INDEX_WRITES.any? { |kind| parent.is_a?(kind) }

        parent.is_a?(Prism::CallNode) && %i[[] []=].include?(parent.name)
      end

      # The key a game adds to the Hash made at +node+ starts each pass as no key: its flag false,
      # its item nil.
      def start_key_absent(node, hash, key)
        @places.write_field(hash, Places::HashPresent.new(key), place(node)).write(false, place(node))
        @places.write_field(hash, key, place(node)).write(nil, place(node))
      end

      # What the variable of an item of a Hash made at +node+ starts as: the item where setup knows
      # it, or a number of its kind where the game works it out. A variable that started as the
      # game's own would be that variable, not a copy of it.
      def made_item_start(node, item)
        return item if !played?(item) || kept_as_object?(item)
        return nil if or_nil?(item) || item.is_a?(Kinds::State)

        case Kinds.of(item)
        when :number then 0
        when :fraction then 0.0
        when :flag then false
        else refuse_not_built!(node, "A Hash made as the game plays, written, holding more than numbers and names")
        end
      end

      # Is +item+ an Array the game keeps in a room of its own (ArrayRoom)?
      def kept_as_room?(item) = item.is_a?(ArrayRoom)

      # Is +item+ the handle of a pool's field (`pool.field_ref`)? A Hash holds it as it is, and a
      # read at its key reads the field. The item is never a variable of the Hash's own.
      #
      # In Ruby `hash[key] = given` puts +given+ in the Hash's entry and leaves what the entry held
      # alone, as `handle = given` does for a local. The field is a place on the console, so the
      # build cannot also keep that entry as a value of its own, and the write is refused
      # (#refuse_write_over_field_handle!) rather than made to change the field, which Ruby does
      # not.
      def field_handle?(item) = item.is_a?(DSL::FieldRef)

      # Does a Hash hold +item+ as the object it is, never as a variable of the Hash's own: an Array
      # room, a pool field's handle, or a format routine's own variable (`block.variable`)? Ruby's
      # Hash holds the variable object, so a store to it shows at the key, and a store through the
      # key changes the variable.
      def kept_as_object?(item) = kept_as_room?(item) || field_handle?(item) || routine_variable?(item)

      def routine_variable?(item) = UnpackingHandles.routine_variable?(item)

      # `hash[key] = given` where the key holds a field's handle, or +given+ is one.
      def refuse_write_over_field_handle!(node, key)
        what = "A write at `[#{key.inspect}]` of a Hash that holds the handle of a field"
        raise Refused.at(place(node), what,
                         why: "In Ruby this write replaces the entry of the Hash and leaves the " \
                              "field as it was. The console cannot keep an entry that is " \
                              "sometimes a handle and sometimes a value.",
                         fix: "To change the field, write the change where the field is kept, not at the Hash entry. " \
                              "To only read it, leave the Hash unwritten.")
      end

      # Does Ruby find +key+ by its value alone, as the keys of a Hash the walk made are found?
      def key_found_by_value?(key) = VALUE_KEYS.any? { |kind| key.instance_of?(kind) } || library_value_key?(key)

      # Did the walk make +hash+ itself, so that no place of setup holds it?
      def hash_made_in_walk?(hash) = @builder.hash_made_in_walk?(hash)

      # Is +key+ a value object of VBlank's own, a `Data` the library made known while building,
      # such as a tile of a data pack's slot (`pack[:video].tile(2)`)? Ruby finds it by what it
      # holds, and it holds nothing the game works out.
      def library_value_key?(key) = key.is_a?(Data) && key.class.name.to_s.start_with?("VBlank::")

      # Is +item+ a variable of the game that VBlank's own code names, as a Hash of them does (`{
      # left: left }`)?
      def library_handle?(item) = library_walk? && item.is_a?(DSL::Value) && item.handle?

      # The calls that see no item of a Hash, or write one. `dig` reads by `[]`, which is noted then
      # (#hash_dug).
      SEES_NO_ITEM = %i[[]= store dig nil? ! equal? frozen? class is_a? kind_of? instance_of?].freeze

      # The calls that see the one key they are given.
      SEES_ONE_KEY = %i[[] fetch key? has_key? include? member? delete].freeze

      # +hash+ is read at +node+ by the call +name+ given +arguments+: the one key it asks, or all
      # the Hash holds. Which `||=` lines must run as the game plays is worked out from this
      # (KeptItems).
      def note_hash_call(node, hash, name, arguments)
        return if SEES_NO_ITEM.include?(name)

        one = SEES_ONE_KEY.include?(name) && !arguments.empty? && known_key?(arguments.first)
        note_hash_read(node, hash, one ? Places::ItemName.new(key: arguments.first) : nil)
      end

      # +hash+ is read at +node+, at the item +name+ (KeptItems::ItemName), or all of it.
      def note_hash_read(node, hash, name = nil)
        return if !hash.instance_of?(Hash) || hash_made_in_walk?(hash)

        @places.note_hash_read(hash, name, place(node), routine: @routine)
      end

      # +name+ asked of +hash+, or NOT_ANSWERED.
      def known_hash_call(node, hash, name, arguments, keywords)
        note_hash_call(node, hash, name, arguments)
        return default_block_call(node, hash, name, arguments, keywords) if hash.default_proc

        merged = name == :merge && known_hash?(hash) && hashes_merged_in(node, arguments, keywords)
        return hash_copy(node, hash, others: merged) if merged

        updated = %i[merge! update].include?(name) && known_hash?(hash) && hashes_merged_in(node, arguments, keywords)
        return hash_updated(node, hash, updated) if updated
        return hash_cleared(node, hash) if name == :clear && arguments.empty? && keywords.empty? && known_hash?(hash)
        return Walk::NOT_ANSWERED unless keywords.empty? && known_hash?(hash)
        return hash_dug(node, hash, arguments) if name == :dig && !arguments.empty?

        case [name, *arguments]
        in [:[]=, key, item] if known_key?(key) then write_hash_item(node, hash, key, item)
        in [:store, key, item] if known_key?(key) then write_hash_item(node, hash, key, item)
        in [:[]=, key, item] if worked_out_key?(hash, key) then write_at_worked_out_key(node, hash, key, item)
        in [:delete, key] if node.block.nil? && known_key?(key) then hash_delete(node, hash, key)
        in [:delete, key] if node.block.nil? && worked_out_key?(hash, key) then delete_at_worked_out_key(node, hash, key)
        in [:[], key] if worked_out_key?(hash, key) then read_at_worked_out_key(node, hash, key, [hash.default])
        in [:fetch, key] if worked_out_key?(hash, key) then read_at_worked_out_key(node, hash, key, [])
        in [:fetch, key, otherwise] if worked_out_key?(hash, key) then read_at_worked_out_key(node, hash, key, [otherwise])
        in [:key? | :has_key? | :include? | :member?, key] if worked_out_key?(hash, key) then worked_out_key_held(node, hash, key)
        in [:[], key] if known_key?(key) then hash_item(node, hash, key)
        in [:fetch, key] if known_key?(key) then hash_fetch(node, hash, key, [])
        in [:fetch, key, otherwise] if known_key?(key) then hash_fetch(node, hash, key, [otherwise])
        in [:key? | :has_key? | :include? | :member?, key] if known_key?(key) then present_flag(node, hash, key) || hash.key?(key)
        in [:dup] then hash_copy(node, hash)
        in [:keys] then hash_items(node, hash, :keys) { hash.keys }
        in [:values] then hash_items(node, hash, :values) { hash.values }
        in [:size | :length | :count] then hash_size(node, hash)
        in [:empty?] then hash_empty(node, hash)
        in [:nil? | :!] then false
        else Walk::NOT_ANSWERED
        end
      end

      # `hash.dig(*keys)`: Ruby's `[]` at each key in turn, so each Hash and Array on the way is
      # read as the game has it now. NOT_ANSWERED where one on the way is neither.
      def hash_dug(node, hash, keys)
        keys.reduce(hash) do |held, key|
          break nil if held.nil?
          return Walk::NOT_ANSWERED unless held.instance_of?(Hash) || held.is_a?(Array) || held.is_a?(ArrayRoom)

          as_walked(apply(node, held, :[], [key], {}), node)
        end
      end

      # A call of +name+ on +hash+ that no line here answers is about to run on +hash+ as setup left
      # it, which is not what the game holds where it writes the Hash or changes its keys.
      def refuse_changed_hash!(node, hash, name)
        refuse_gained_keys!(node, hash, "`#{name}`")
        refuse_not_built!(node, "`#{name}` of a Hash that the game changes") if hash_changed?(hash)
      end

      # The keys or the values of +hash+ as an Array, one for the whole build, as what setup left in it is.
      def hash_items(node, hash, name)
        refuse_gained_keys!(node, hash, "`#{name}`")
        return changed_hash_values(node, hash) if name == :values && hash_changed?(hash)
        # A Hash the walk made changes as the walk writes it, so what it holds is asked each time.
        return yield.freeze if hash_made_in_walk?(hash)

        ((@builder.hash_items[hash] ||= {})[name] ||= yield.freeze)
      end

      # The values of +hash+, which the game changes, as an Array of what each holds now: made where
      # the line runs, so it is the numbers then, as Ruby's `values` is.
      def changed_hash_values(node, hash)
        items = hash.each_key.map { |key| taken(hash_item(node, hash, key)) }
        make_array(node, items)
      end

      # `hash.map { |key, value| ... }` or `hash.sum { ... }` at +node+, +hash+ a Hash setup made:
      # the block walked once for each pair, in the Hash's order, handed the key and what the item
      # holds as the walk reaches it. `map` gives the Array of what the blocks gave, and `sum` their
      # total, as Ruby adds them from 0.
      def hash_block_walk(node, hash, block)
        note_hash_read(node, hash)
        refuse_gained_keys!(node, hash, "`#{node.name}`")
        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `#{node.name}`") if jump
        # `select`, `filter` and `reject` hand the key and the value as two; `map` and `sum` hand
        # the pair.
        one_name = !HASH_FILTERS.include?(node.name) && parameter_names(block, taking_apart: true).size == 1
        return hash_walked_with_index(node, hash, block) if node.name == :each_with_index

        answers = hash.each_key.map do |key|
          given = one_name ? [make_array(node, [key, taken(hash_item(node, hash, key))])] : [key, hash_item(node, hash, key)]
          taken(in_written_out_round(block_locals(block, given)) { block.body && value(block.body) })
        end
        return hash_kept_by(node, hash, answers) if HASH_FILTERS.include?(node.name)
        return make_array(node, answers) if node.name == :map

        answers.reduce(0) { |total, answer| apply(node, total, :+, [settled(answer, node)], {}) }
      end

      # `hash.each_with_index { |(key, value), at| ... }` at +node+: the block walked once for each
      # pair, in the Hash's order, handed the pair and its place. Gives the Hash.
      def hash_walked_with_index(node, hash, block)
        hash.each_key.with_index do |key, at|
          pair = make_array(node, [key, taken(hash_item(node, hash, key))])
          # What the block gives is not used, so a last line that paints is no answer to keep.
          in_written_out_round(block_locals(block, [pair, at])) { block.body && statement(block.body) }
        end
        hash
      end

      # +hash+ as `select`, `filter` or `reject` at +node+ keeps it, +answers+ being what the
      # block gave for each pair: a copy holding those pairs. Where the game works the test out,
      # the copy holds the key as a flag (Places::HashPresent) that the test sets.
      def hash_kept_by(node, hash, answers)
        taken_answers = answers.map { |answer| settled(answer, node) }
        pairs = hash.keys.zip(taken_answers)
        tests = pairs.select { |_key, answer| played?(answer) }.to_h
        keys = pairs.filter_map { |key, answer| key if tests.key?(key) || (node.name == :reject) == !answer }
        hash_copy(node, hash, kept: keys, tests: tests)
      end

      # The flag of each key of the copy +copy+ that `select` or `reject` at +node+ keeps by a test
      # the game works out: the key is held where the test holds, and its item is nil where it is
      # not.
      def start_keys_by_tests(node, copy, tests)
        tests.each do |key, answer|
          flag = @places.write_field(copy, Places::HashPresent.new(key), place(node))
          item = @places.write_field(copy, key, place(node))
          played_branch(node, truth(answer), [], wanted: false) do |met|
            kept = met == (node.name != :reject)
            flag.write(kept, place(node))
            item.write(nil, place(node)) unless kept
          end
        end
      end

      # The item of +hash+ at +key+, a key it holds or the default's: the variable of an item the game changes, or
      # what setup left there.
      def hash_item(node, hash, key)
        # A frozen Hash has no variable to read: a write of it stops the game or refuses the build.
        return hash[key] if hash.frozen? || !@places.played_field?(hash, key)

        @builder.note_walking_body(self)
        variable = @places.read_field(hash, key, place(node))
        keep_which_handle(variable, node)
        variable.read
      end

      # --- a key the game adds or deletes ---

      # The flag that says whether +hash+ holds +key+ as the game plays, or nil where only setup
      # decides it.
      def present_flag(node, hash, key)
        name = Places::HashPresent.new(key)
        return nil unless @places.played_field?(hash, name)

        @places.read_field(hash, name, place(node)).read
      end

      # The keys of +hash+ whose presence the game decides as it plays.
      def played_present_keys(hash) = hash.instance_of?(Hash) ? @places.present_keys(hash) : []

      # Refuses +what+ of a Hash that gains or loses a key as the game plays: its keys, in an order,
      # are known only as it plays.
      def refuse_gained_keys!(node, hash, what)
        return if played_present_keys(hash).empty?

        filled = @places.items_made_in_play(hash)
        raise Refused.not_built_with_fix(place(node), "#{what} of a Hash that gains or loses a key while the game plays",
                                    why: "The keys such a Hash holds are known only as the game plays.#{filled_in_play_words(filled)}",
                                    fix: filled ? FILLED_HASH_FIX : "To fix this, ask the key you want with `key?`, or walk the Hash with `each`.")
      end

      FILLED_HASH_FIX = "To fix this, make the items above the game loop. If the game adds only one key, " \
                        "you can also walk the Hash with `each`."

      # For a Hash that `||=` fills as the game plays (+filled+, KeptItems::PlayedItemsKey), the
      # line of it and why it does, else nothing.
      def filled_in_play_words(filled)
        filled ? " The `||=` at #{filled.line} fills this Hash while the game plays. #{filled.why}" : ""
      end

      # `fetch(key)` or `fetch(key, otherwise)` (+missing+ holds the fallback, or nothing): the
      # item, or the fallback or Ruby's KeyError where the Hash lacks the key, as the game plays
      # where it decides.
      def hash_fetch(node, hash, key, missing, &absent)
        absent ||= lambda do
          missing.empty? ? @builder.stop_here!("#{place(node)}: key not found: #{key.inspect} (KeyError)") : missing.first
        end
        flag = present_flag(node, hash, key)
        unless flag
          return hash_item(node, hash, key) if hash.key?(key)

          return absent.call
        end

        played_branch(node, truth(flag), [], wanted: true) do |held|
          next hash_item(node, hash, key) if held

          absent.call
        end
      end

      # The number of keys +hash+ holds: the ones setup made, less and plus one for each that the
      # game adds or deletes, as it plays.
      def hash_size(node, hash)
        optional = played_present_keys(hash)
        return hash.size if optional.empty?

        size = @builder.hidden_variable(:copy)
        size.write_value((hash.keys - optional).size)
        optional.each do |key|
          truth(present_flag(node, hash, key)).open_branch
          size.write_value(size + 1)
          @builder.close_branch
        end
        size
      end

      # `empty?` of +hash+.
      def hash_empty(node, hash)
        optional = played_present_keys(hash)
        return hash.empty? if optional.empty?
        return false unless (hash.keys - optional).empty?

        (hash_size(node, hash) == 0) # rubocop:disable Style/NumericPredicate -- the game's test
      end

      # Does a line of the game write or add an item of +hash+?
      def hash_changed?(hash)
        hash.each_key.any? { |key| @places.played_field?(hash, key) } || !played_present_keys(hash).empty?
      end

      # --- delete ---

      # `hash.delete(key)`: Ruby gives the item the key held, or nil where it held none, and the
      # Hash no longer holds the key. Its flag is cleared and its item is nil, as a key never added
      # has.
      def hash_delete(node, hash, key)
        site = @builder.hash_made_site(hash)
        unless site && made_hash_kept?(site)
          return delete_walk_made_item(hash, key) if hash_made_in_walk?(hash) && !hash.frozen? && @played_depth.zero?

          if site
            @places.note_found(Places::MadeHashKey.new(site: site))
            return hash[key]
          end
        end

        flag = Places::HashPresent.new(key)
        return nil unless hash.key?(key) || @places.played_field?(hash, flag)

        refuse_hash_item_unwritable!(node, hash, key)
        @places.note_found(Places::HashDeleted.new(path: @places.path_of(hash), key: key))
        held = taken(hash_item(node, hash, key))
        @places.write_field(hash, flag, place(node)).write(false, place(node))
        @places.write_field(hash, key, place(node)).write(nil, place(node))
        settled(held, node)
      end

      # `hash.merge!(other)` or `update`: each key of the Hashes in +others+ is written, in order,
      # as `[]=` writes it.
      def hash_updated(node, hash, others)
        others.each do |other|
          other.each_key { |key| write_hash_item(node, hash, key, settled(taken(hash_item(node, other, key)), node)) }
        end
        hash
      end

      # `hash.clear`: every key the Hash holds is deleted.
      def hash_cleared(node, hash)
        [*hash.keys, *played_present_keys(hash)].uniq.each { |key| hash_delete(node, hash, key) }
        hash
      end

      def refuse_hash_item_unwritable!(node, hash, key)
        refuse_not_built!(node, "A Hash item at a key that is not a Symbol or a whole number, written") unless key.instance_of?(Symbol) || key.instance_of?(Integer)
        refuse_not_built!(node, "A Hash that no local of setup holds, written") if @places.path_of(hash).nil?
        stop_on_frozen!(node, hash)
      end

      # --- a key the game works out, in a Hash the game changes ---

      # The keys +hash+ may hold, of the kind of +key+, a key the game works out: the ones its
      # source writes, and the whole numbers below the most that +key+ is proved to be.
      def possible_keys_for_worked_out_key(hash, key, growing: false)
        kind = Kinds.of(key)
        keys = [*hash.keys, *played_present_keys(hash)].uniq.select { |each| Kinds.of(each) == kind }
        below = kind == :number ? @builder.place_below(key) : nil
        keys |= (0...below).to_a if below && below <= Loops::MOST_ROUNDS_WRITTEN_OUT
        keys |= [true, false] if growing && kind == :flag
        keys |= key_names(key) || [] if growing && kind == :state
        kind == :number ? keys.sort : keys
      end

      # The Symbols +key+, a place that holds one, may hold, or nil where the build does not know
      # them.
      def key_names(key) = (key.is_a?(Kinds::State) ? key.handle : key).names&.names

      # Runs the block for each key +key+, a key the game works out, may be, on a side of a test of
      # which it is, and with nil on the side where it is none. Gives what the block gave, as a
      # branch of the game does.
      def at_worked_out_key(node, hash, key, wanted: true, growing: false, &arm)
        if or_nil?(key)
          return played_branch(node, key.present_test(@builder), [], wanted: wanted) do |present|
            present ? at_worked_out_key(node, hash, key.held(@builder), wanted: wanted, growing: growing, &arm) : arm.call(nil)
          end
        end

        keys = possible_keys_for_worked_out_key(hash, key, growing: growing)
        return arm.call(nil) if keys.empty?
        return at_flag_key(node, hash, key, keys, wanted, &arm) if key_kind(key) == :flag

        number = stepped_place(key.is_a?(Kinds::State) ? key.handle : key)
        sides = lambda do |left|
          return arm.call(nil) if left.empty?

          one, *rest = left
          test = truth(number == key_number(node, one))
          played_branch(node, test, [], wanted: wanted) { |held| held ? arm.call(one) : sides.call(rest) }
        end
        sides.call(keys)
      end

      # A key that is true or false, as the game works it out.
      def at_flag_key(node, hash, key, keys, wanted, &arm)
        played_branch(node, truth(key), [], wanted: wanted) { |held| arm.call(held) if keys.include?(held) }
      end

      # `hash[key] = given` where +key+ is one the game works out: the item at the key it is,
      # written as a key setup wrote is. A key none of the Hash's own, which Ruby would add, stops
      # the game: the Hash keeps the keys the source writes.
      def write_at_worked_out_key(node, hash, key, given)
        if possible_keys_for_worked_out_key(hash, key, growing: true).empty?
          raise Refused.not_built_with_fix(place(node), "`[]=` at a key the game works out, in a Hash with no key like it",
                                      why: "A Hash the game keeps has a place for each key the code writes, and none of them is a key the game works out.",
                                      fix: "To fix this, write the keys in the Hash, or keep the values in an Array.")
        end
        kept = taken(given)
        at_worked_out_key(node, hash, key, wanted: false, growing: true) do |known|
          next write_hash_item(node, hash, known, settled(kept, node)) unless known.nil?

          @builder.stop_here!("#{place(node)}: a key worked out as the game plays is none of the keys " \
                              "the Hash was written with, and a Hash the game keeps cannot take a new one")
        end
        settled(kept, node)
      end

      # `hash.delete(key)` where +key+ is one the game works out.
      def delete_at_worked_out_key(node, hash, key)
        at_worked_out_key(node, hash, key) { |known| known.nil? ? nil : hash_delete(node, hash, known) }
      end

      # The item at +key+, a key the game works out, of a Hash the game changes, or +missing+ where
      # it holds none.
      def read_changed_at_worked_out_key(node, hash, key, missing)
        at_worked_out_key(node, hash, key) do |known|
          next hash_fetch(node, hash, known, missing) unless known.nil?

          missing.empty? ? @builder.stop_here!("#{place(node)}: key not found: #{key.inspect} (KeyError)") : missing.first
        end
      end

      # `hash[key] = given`: the variable of the item at +key+ is given it. A key the Hash lacks would make it
      # longer, which a Hash the console keeps cannot.
      def write_hash_item(node, hash, key, given)
        held = hash.key?(key) ? hash[key] : nil
        held = held.value if held.is_a?(Order::Taken)
        refuse_write_over_field_handle!(node, key) if field_handle?(held) || field_handle?(given)
        @builder.unmade_handles.note_only_built_with_tests(not_built_refusal(node, "`[]=` given a value that may be nil")) if or_nil?(given)

        site = @builder.hash_made_site(hash)
        unless site && made_hash_kept?(site)
          # A Hash the walk made itself, from a literal or `to_h`, lives only while its pass is
          # built: a key added to it is Ruby's own work, and costs the console nothing.
          return set_walk_made_item(hash, key, given) if hash_made_in_walk?(hash) && !hash.frozen? && !played?(given) &&
                                                         key_found_by_value?(key) && @played_depth.zero?
          return note_made_hash_written(node, hash, key, given, site) if site
        end

        refuse_not_built!(node, "A Hash item at a key that is not a Symbol or a whole number, written") unless key.instance_of?(Symbol) || key.instance_of?(Integer)
        refuse_not_built!(node, "A Hash that no local of setup holds, written") if @places.path_of(hash).nil?
        stop_on_frozen!(node, hash)
        @builder.note_walking_body(self)
        @places.note_found(Places::HashReadded.new(path: @places.path_of(hash), key: key)) if @places.deleted?(hash, key)
        mark_key_present(node, hash, key) if !hash.key?(key) || @places.played_field?(hash, Places::HashPresent.new(key))
        note_handle_made_by_body(node, key, given, named_anyway: true, owner: hash)
        give_handle_or_value(@places.write_field(hash, key, place(node)), given, node)
      end

      # Ruby's own `[]=` and `delete`, done while building on a Hash the walk made. A place then
      # holds something else, and such a Hash can be one the walk of setup's objects reaches: the
      # one made ahead for a loop to bring round is (Choices#make_stand_in).
      private def set_walk_made_item(hash, key, given)
        hash[key] = given
        @builder.note_walk_made_hash_change
        @places.forget_holders
        given
      end

      private def delete_walk_made_item(hash, key)
        item = hash.delete(key)
        @builder.note_walk_made_hash_change
        @places.forget_holders
        item
      end

      # +key+ of +hash+ is held from here on: its flag is set, so a key the game adds is a slot and a flag, as
      # every key the source writes is known while building.
      def mark_key_present(node, hash, key)
        refuse_not_built!(node, "A Hash with a default, given a key as the game plays") unless hash.default.nil?
        @places.write_field(hash, Places::HashPresent.new(key), place(node)).write(true, place(node))
      end

      # `hash[key] = given` where +hash+, made by the literal known by +site+, is written in a way
      # the build cannot do while building: the game is built again knowing the line (MadeHashKey),
      # and its items are variables then. This build goes on, and is thrown away.
      def note_made_hash_written(node, hash, key, given, site)
        refuse_not_built!(node, "A Hash item at a key that is not a Symbol or a whole number, written") unless key.instance_of?(Symbol) || key.instance_of?(Integer)
        plain = [Numeric, Symbol, TrueClass, FalseClass]
        holdable = lambda do |item|
          item.nil? || played?(item) || kept_as_object?(item) ||
            plain.any? { |kind| item.is_a?(kind) }
        end
        unless hash.each_value.all?(&holdable)
          refuse_not_built!(node, "A Hash made as the game plays, written, holding more than numbers and names")
        end
        @places.note_found(Places::MadeHashKey.new(site: site))
        given
      end

      # What a walk of +hash+ by +name+ goes round (Loops::Rounds), or nil where it is none.
      def hash_walk(node, name, hash, arguments)
        # A walk looks no key up, so a key of any kind is handed on.
        return nil unless WALKS.key?(name) && arguments.empty?

        note_hash_read(node, hash)
        pairs = hash.to_a
        added = played_present_keys(hash) - hash.keys
        refuse_walk_order!(node, added) if added.size > 1
        readded = played_present_keys(hash).select { |key| @places.readded?(hash, key) }
        refuse_walk_order!(node, readded) unless readded.empty?
        added.each { |key| pairs << [key, nil] }
        present = lambda do |at|
          key = pairs[at].first
          present_flag(node, hash, key)
        end
        item = lambda do |at|
          return walked_table_pair(node, hash, pairs, WALKS.fetch(name), at) if played?(at)

          held = hash_item(node, hash, pairs[at].first)
          note_item_used(held, hash)
          { pair: [pairs[at].first, held], key: pairs[at].first, value: held }.fetch(WALKS.fetch(name))
        end
        Loops::Rounds.new(count: pairs.size, values: ->(_at) { [] }, item: item, present: played_present_keys(hash).empty? ? nil : present)
      end

      # The key or the value, or the pair (+wanted+), of round +at+ of a walk the game runs of a
      # Hash of
      # +pairs+ that setup made and no line changes: read from a table of the keys and one of the items.
      def walked_table_pair(node, hash, pairs, wanted, at)
        refuse_not_built!(node, "A walk of a Hash that the game changes and leaves part way") if hash_changed?(hash)

        key = wanted == :value ? nil : walked_item(node, pairs.map(&:first), at)
        held = wanted == :key ? nil : walked_item(node, pairs.map(&:last), at)
        { pair: [key, held], key: key, value: held }.fetch(wanted)
      end

      # Ruby walks a Hash in the order its keys were added, which two keys the game adds as it plays
      # have no one answer to.
      def refuse_walk_order!(node, keys)
        raise Refused.at(place(node), "A walk of a Hash whose keys the game adds in an order it works out (#{keys.map(&:inspect).join(', ')})",
                         why: "Ruby walks a Hash in the order its keys were added, and the game adds these as it plays.",
                         fix: "To fix this, ask each key by name, or walk an Array.")
      end

      # Is +node+ `map` or `sum` given a block, on +receiver+, a Hash setup made whose keys are
      # known?
      def hash_block_walk?(node, receiver, arguments, keywords)
        HASH_BLOCK_WALKS.include?(node.name) && node.block.is_a?(Prism::BlockNode) && arguments.empty? && keywords.empty? &&
          receiver.instance_of?(Hash) && known_hash?(receiver)
      end

      # Is +hash+ one whose items Ruby finds by a key alone, with nothing of the game's run?
      def known_hash?(hash) = hash.default_proc.nil? && known_keys?(hash)

      def known_keys?(hash)
        hash.compare_by_identity? || hash.each_key.all? { |key| known_key?(key) }
      end

      # --- a default block ---

      # The calls that see which keys a Hash holds, which a default block's store changes.
      SEES_STORED_KEYS = %i[
        []= store size length count keys values each each_pair each_key each_value key? has_key?
        include? member? fetch dig to_a to_h empty? delete any? all? none? map sum
        clear first key == merge! select reject! transform_values! default_proc=
      ].freeze

      # +name+ asked of +hash+, a Hash made with a default block. Only a read at a key is built,
      # and only where the block is a function of the key (DefaultBlocks); the one write it
      # allows is the store of that block itself.
      def default_block_call(node, hash, name, arguments, keywords)
        if name == :[]= && arguments.size == 2 && keywords.empty? && inside_default_block_of?(hash)
          return arguments.last
        end

        if SEES_STORED_KEYS.include?(name)
          refuse_default_block!(node, "The Hash holds the keys the block stores.")
        end
        return Walk::NOT_ANSWERED unless name == :[] && arguments.one? && keywords.empty?

        default_block_read(node, hash, arguments.first)
      end

      # Is the walk of the block `hash` was made with, as the walk of that block's own line?
      def inside_default_block_of?(hash)
        written = Source.tree_of(hash.default_proc)
        written.file == @found.file &&
          written.node.location.start_offset == @found.node.location.start_offset
      end

      # `hash[key]` of a Hash made with a default block: the item the Hash holds, or what the block
      # gives.
      def default_block_read(node, hash, key)
        written = Source.tree_of(hash.default_proc)
        known = known_key?(key) && known_keys?(hash)
        return hash[key] if known && hash.key?(key)
        return Walk::NOT_ANSWERED unless known || worked_out_key?(hash, key)

        unless DefaultBlocks.function_of_key?(written.node)
          refuse_default_block!(node, "The block does more than work out an item from the key.")
        end
        return default_block_run(node, hash, key) if known

        default_block_picked(node, hash, key)
      end

      # What the block gives for +key+, known while building: the block runs as Ruby on a copy of
      # +hash+, so the store it makes leaves the Hash setup made as it was.
      def default_block_run(node, hash, key)
        hash.dup[key]
      rescue StandardError => e
        @builder.stop_here!("#{place(node)}: #{e.message} (#{e.class})")
      end

      # +hash[key]+ at a key the game works out: the item the Hash holds where it holds the key,
      # else the block's.
      def default_block_picked(node, hash, key)
        held = worked_out_key_held(node, hash, key)
        stored = -> { read_at_worked_out_key(node, hash, key, [nil]) }
        computed = -> { walk_proc(node, hash.default_proc, [hash, key], {}) }
        return (held ? stored : computed).call unless played?(held)

        played_branch(node, truth(held), [], wanted: true) do |is_held|
          (is_held ? stored : computed).call
        end
      end

      def refuse_default_block!(node, why)
        fix = "To fix this, read the Hash at a key the game knows, or write the block as " \
              "`{ |h, k| h[k] = value }` with a value made from `k` alone."
        raise Refused.at(place(node), "The default block of this Hash", why: why, fix: fix)
      end

      # Does Ruby find +key+, known while building, by its value or by which object it is? A key made of words
      # (CoreEffects.words?, a step `[:make, 3]`) is found by Ruby's own `hash` and `eql?` of its items, which ask the
      # game nothing.
      def known_key?(key)
        return false if played?(key)
        return true if VALUE_KEYS.any? { |kind| key.instance_of?(kind) } || CoreEffects.words?(key)

        # Kernel's own methods, however the object answers.
        %i[hash eql?].all? { |name| Kernel.instance_method(:method).bind_call(key, name).owner == Kernel } # rubocop:disable VBlank/ReachAround -- whose method a key's is
      end

      # --- a key the game works out ---

      # Is +key+ one the game works out, of a kind looked up in +hash+? Each key of +hash+ is one a played key is
      # equal to as Ruby's `eql?` has it, or is of another kind and never is.
      def worked_out_key?(hash, key)
        played?(key) && WORKED_OUT_KEYS.include?(key_kind(key)) && hash.each_key.all? { |each| looked_up_key?(each) }
      end

      # The kind of +key+. One that may be nil has the kind it is where it is not.
      def key_kind(key) = or_nil?(key) ? key.kind : Kinds.of(key)

      def looked_up_key?(key) = [Symbol, TrueClass, FalseClass, NilClass].any? { |kind| key.instance_of?(kind) } || word?(key)

      def word?(value) = value.instance_of?(Integer) && kept_in_word?(value)

      # The item of +hash+ at +key+, or what +missing+ holds where it has none: the Hash's default or `fetch`'s
      # fallback, or nothing, where Ruby's KeyError stops the game. Items of one kind a table holds, nil aside.
      def read_at_worked_out_key(node, hash, key, missing)
        return read_changed_at_worked_out_key(node, hash, key, missing) if hash_changed?(hash)

        slots = key_slots(hash, key_kind(key))
        return picked_hash_lists(node, slots, key) if missing.empty? && lists_only?(slots.items)
        return Walk::NOT_ANSWERED unless slots.items.none? { |item| played?(item) } && (data_items?(slots.items, missing) || table_items?([*slots.items, *missing]))

        return found_in_search(node, slots, key, missing.first) if searched_in_table?(slots, key) && missing.compact.one? && slots.items.none?(&:nil?)

        at = read_key_slot(node, slots, key)
        count = slots.keys.size
        return read_at_slot(node, slots.items, at, count, missing.first) unless missing.empty?

        message = "#{place(node)}: key not found (KeyError)"
        return @builder.stop_here!(message) if count.zero?

        stop_where(at >= count) { message }
        # Data objects are read by `[]`, though the line wrote `fetch`: the KeyError above has
        # stopped each key that is none, so the slot has an item and `fetch` has no IndexError left
        # to raise. Plain values are read by `fetch`, whose answer the game does not have to test
        # for nil.
        counted_below(at, count) { known_array_call(node, slots.items, data_items?(slots.items, missing) ? :[] : :fetch, [at], {}) }
      end

      # The list at +key+, a key the game works out, of a Hash whose items at those keys are lists.
      def picked_hash_lists(node, slots, key)
        pick_list(node, slots.items, key_slot(node, slots, key), "#{place(node)}: key not found (KeyError)")
      end

      # Are +items+ objects of one `Data` class, which no line changes, with nothing to give where the key is none? The
      # game stops where it reads one, as a place past the end of an Array of objects does, so a missing key gives no
      # nil to test.
      def data_items?(items, missing)
        return false unless missing.compact.empty? && items.any?

        items.all? { |item| item.is_a?(Data) && item.instance_of?(items.first.class) && item.frozen? }
      end

      # The item of +items+ at +at+, a slot from #key_slot, or +otherwise+ at slot +count+.
      def read_at_slot(node, items, at, count, otherwise)
        return otherwise if count.zero?

        given = otherwise.nil? ? [at] : [at, otherwise]
        counted_below(at, count + 1) { reading_by_key { known_array_call(node, items, otherwise.nil? ? :[] : :fetch, given, {}) } }
      end

      # A Hash keeps its items as an Array, read at the slot of the key. The nil there is for a key
      # the Hash lacks, the game's own nil, and not a read past an Array's end.
      def reading_by_key
        outer = @ruby_compiler_key_read
        @ruby_compiler_key_read = true
        yield
      ensure
        @ruby_compiler_key_read = outer
      end

      # Does +hash+ hold +key+, a key the game works out?
      def worked_out_key_held(node, hash, key)
        # The slots are the keys setup wrote. A Hash that gains or loses a key is asked of each
        # key it may hold, by its flag.
        if hash_changed?(hash)
          return at_worked_out_key(node, hash, key) { |known| known.nil? ? false : present_flag(node, hash, known) || hash.key?(known) }
        end

        slots = key_slots(hash, key_kind(key))
        at = read_key_slot(node, slots, key)
        at.is_a?(Integer) ? false : at != slots.keys.size
      end

      # What the block gives, where the walk knows +at+ is 0 or more and below +count+. A bound a
      # build before found of +at+ can be higher: a slot holds +count+ itself for a key the Hash
      # does not hold, which is ruled out here.
      def counted_below(at, count, &)
        return yield unless at.handle?

        below = @builder.place_below(at)
        return yield if below && below <= count

        @builder.counting_below(at.name, count, &)
      end

      # Is each of +items+ nil, or one kind of item a table holds, known while building or worked out? An item of
      # the Hash's own that the game works out is a `var` line's number, which is refused (VarCopies).
      def table_items?(items)
        present = items.compact
        kinds = present.map { |item| Kinds.of(item) }.uniq
        kinds.size < 2 && present.all? { |item| played?(item) || item == true || item == false || item.is_a?(Symbol) || table_number?(item) }
      end

      def table_number?(item)
        return word?(item) unless item.instance_of?(Float)

        item.finite? && kept_in_word?(DSL::Fraction.scale(item, DSL::Fraction::DEFAULT_BITS))
      end

      # The keys of +hash+ of +kind+, whole numbers from the smallest, and the items at them.
      def key_slots(hash, kind)
        (@builder.hash_items[hash] ||= {})[[:slots, kind]] ||= begin
          keys = hash.keys.select { |key| Kinds.of(key) == kind }
          keys = keys.sort if kind == :number
          KeySlots.new(keys: keys.freeze, items: keys.map { |key| hash.fetch(key) }.freeze)
        end
      end

      # Is +name+ a read of +hash+ by a key that may be nil, which the read can take as it
      # takes a key the Hash lacks? `fetch` with no fallback stops there as Ruby raises, only
      # where the line runs, so one behind `key?` never does. A write adds the key, so it is
      # not one.
      def reads_by_key?(hash, name, arguments)
        return false unless hash.instance_of?(Hash) && !hash.default_proc && known_hash?(hash) && !hash.key?(nil)

        case name
        when :[], :key?, :has_key?, :include?, :member? then arguments.size == 1
        when :fetch then arguments.size == 1 || (arguments.size == 2 && !or_nil?(arguments.last))
        else false
        end
      end

      # The slot a read looks +key+ up at. Where +key+ is nil it is the slot of no key.
      def read_key_slot(node, slots, key)
        return key_slot(node, slots, key) unless or_nil?(key) && !slots.keys.empty?

        at = @builder.hidden_variable(:copy)
        at.write_value(slots.keys.size)
        where_key_present(key) { |number| at.write_value(key_slot(node, slots, number)) }
        at
      end

      # Runs the block where +key+, which may be nil, is not, with the number it is there.
      def where_key_present(key)
        key.present_test(@builder).open_branch
        yield key.held(@builder)
        @builder.close_branch
      end

      # The slot of +key+ in +slots+: its place among the keys, or their count where it is none of them. A key of
      # a kind the Hash holds none of is at slot 0 of none.
      def key_slot(node, slots, key)
        keys = slots.keys
        if keys.empty?
          unused_until_asked(key.is_a?(Kinds::State) ? key.handle : key)
          return 0
        end
        return flag_slot(keys, key) if key_kind(key) == :flag
        return run_slot(keys, key) if key.is_a?(DSL::Value) && keys.last - keys.first == keys.size - 1

        searched_slot(node, keys, key)
      end

      # A slot from the key less the first of +keys+, a run of whole numbers.
      def run_slot(keys, key)
        below = @builder.place_below(key)
        return key if keys.first.zero? && below && below <= keys.size + 1

        at = @builder.hidden_variable(:copy)
        at.write_value(keys.first.zero? ? key : key - keys.first)
        ((at < 0) | (at >= keys.size)).open_branch # rubocop:disable Style/NumericPredicate -- the game's test
        at.write_value(keys.size)
        @builder.close_branch
        at
      end

      # The slot of a flag among +keys+, true and false.
      def flag_slot(keys, key)
        at = @builder.hidden_variable(:copy)
        at.write_value(keys.index(false) || keys.size)
        truth(key).open_branch
        at.write_value(keys.index(true) || keys.size)
        @builder.close_branch
        at
      end

      # The slot of +key+ found by comparing it with each of +keys+, or with each entry of a table of them.
      def searched_slot(node, keys, key)
        number = stepped_place(key.is_a?(Kinds::State) ? key.handle : key)
        at = @builder.hidden_variable(:copy)
        at.write_value(keys.size)
        if keys.size > MOST_KEYS_TESTED
          search_table(node, keys, number) { |each| at.write_value(each) }
        else
          keys.each_with_index { |each, slot| slot_where(number == key_number(node, each), at, slot) }
        end
        at
      end

      # Are the keys of +slots+ that +key+ is looked up among found by a search of a table?
      def searched_in_table?(slots, key)
        keys = slots.keys
        keys.size > MOST_KEYS_TESTED && key_kind(key) != :flag && !(key.is_a?(DSL::Value) && keys.last - keys.first == keys.size - 1)
      end

      # The item of +slots+ at +key+, or +otherwise+, read in the round of the search that finds the key: one
      # test a round, and the read where it holds, as a game of the console's own walks a table of pairs.
      def found_in_search(node, slots, key, otherwise)
        found = Kinds::Variable.made(@builder, :looked_up, otherwise, place(node))
        search = lambda do |given|
          number = stepped_place(given.is_a?(Kinds::State) ? given.handle : given)
          search_table(node, slots.keys, number) do |each|
            found.write(counted_below(each, slots.keys.size) { reading_by_key { known_array_call(node, slots.items, :[], [each], {}) } }, place(node))
          end
        end
        or_nil?(key) ? where_key_present(key, &search) : search.call(key)
        found.read
      end

      # A walk of a table of +keys+ that runs the block given the place of the one equal to +number+, and leaves.
      def search_table(node, keys, number)
        table = @builder.array_tables.of(keys, written_array(node), place(node)) { Kinds.of(keys.first) }
        @builder.repeat(keys.size) do |each|
          (table.read_number(each) == number).open_branch
          yield each
          @builder.record_loop_jump(:break)
          @builder.close_branch
        end
      end

      # The number +key+, a whole number or a Symbol, is kept as.
      def key_number(node, key) = key.is_a?(Symbol) ? @builder.state_number(key, place(node)) : key

      def slot_where(test, at, slot)
        test.open_branch
        at.write_value(slot)
        @builder.close_branch
      end
    end
  end
end
