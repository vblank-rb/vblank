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
    module KnownHashes
      # The keys that Ruby finds by their value.
      VALUE_KEYS = [Symbol, Integer, String, NilClass, TrueClass, FalseClass].freeze

      # The walks of a Hash, and what a round hands its block.
      WALKS = Ractor.make_shareable({ each: :pair, each_pair: :pair, each_key: :key, each_value: :value })

      # The calls given a block that make a Hash of the pairs they keep.
      HASH_FILTERS = %i[select filter reject].freeze

      # The calls given a block that walk the Hash's pairs once each as the build goes
      # (#hash_block_walk).
      HASH_BLOCK_WALKS = [:map, :sum, *HASH_FILTERS].freeze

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

          item = settled(value(element.value), element)
          refuse_not_built!(element, "`#{node.slice}`") if item.is_a?(Kinds::Made) || (played?(item) && !library_handle?(item) && !held_as_variable?(item))

          made[key] = item
        end.tap { |made| made_by_line(node, made, copied: made.each_value.any? { |item| held_as_variable?(item) }) }
      end

      # `**other` written in the literal at +node+: its pairs go into +made+ as `merge` takes them.
      def splatted_into(node, element, made)
        other = element.value && value(element.value)
        unless other.nil? || (other.instance_of?(Hash) && known_hash?(other))
          refuse_not_built!(element, "`#{element.slice}` in a Hash, of something that setup did not make as a Hash")
        end
        return if other.nil?

        refuse_gained_keys!(node, other, "A `**`")
        other.each_key { |key| made[key] = hash_item(node, other, key) }
      end

      # Is +item+ a number, a fraction or true or false that the game works out, which a Hash made
      # as the game plays keeps in a variable of its own?
      def held_as_variable?(item) = played?(item) && !library_handle?(item) && %i[number fraction flag].include?(Kinds.of(item))

      # +hash+, what the line at +node+ made, a literal or a copy of another Hash: noted as the
      # walk's own. Where the game was found to write it, or it holds numbers the game works out
      # that change after it is made (a copy of a Hash the game changes), its items are variables
      # set here (MadeHashKey).
      def made_by_line(node, hash, copied: false, kept_by_tests: {})
        site = @builder.variable_site([:made_hash, node.location.start_offset].freeze, place(node))
        @builder.note_hash_made_in_walk(hash, site)
        return hash if @builder.outside_frame?

        played_items = hash.each_value.any? { |item| played?(item) }
        @places.note_found(Places::MadeHashKey.new(site: site)) if copied && (played_items || kept_by_tests.any?)
        if made_hash_kept?(site)
          start_made_hash_items(node, hash, site)
          start_keys_by_tests(node, hash, kept_by_tests)
        end
        hash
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

        keywords.empty? ? given : [*given, keywords.dup]
      end

      # Does the game write the Hash that the literal known by +site+ makes, so that its items are
      # variables?
      def made_hash_kept?(site) = @places.known?(Places::MadeHashKey.new(site: site))

      # The items of +hash+, which the literal at +node+ made, set into their variables: Ruby makes
      # the Hash again each time the line runs, so each item starts again as the literal gives it.
      # The variables are the same ones each time, named by the line.
      def start_made_hash_items(node, hash, site)
        @places.note_made_hash(hash, [:"hash_made_on_line_#{node.location.start_line}_column_#{node.location.start_column}"])
        items = hash.dup
        hash.each_key { |key| hash[key] = made_item_start(node, items.fetch(key)) }
        # An Array item is a room the literal made: it is not a variable, and a line that changes it
        # changes the room (ArrayRoom).
        items.each { |key, item| write_hash_item(node, hash, key, item) unless kept_as_room?(item) }
        (played_present_keys(hash) - items.keys).each { |key| start_key_absent(node, hash, key) }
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
        return item if !played?(item) || kept_as_room?(item)

        case Kinds.of(item)
        when :number then 0
        when :fraction then 0.0
        when :flag then false
        else refuse_not_built!(node, "A Hash made as the game plays, written, holding more than numbers and names")
        end
      end

      # Is +item+ an Array the game keeps in a room of its own (ArrayRoom)?
      def kept_as_room?(item) = item.is_a?(ArrayRoom)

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

      # +name+ asked of +hash+, or NOT_ANSWERED.
      def known_hash_call(node, hash, name, arguments, keywords)
        merged = name == :merge && known_hash?(hash) && hashes_merged_in(node, arguments, keywords)
        return hash_copy(node, hash, others: merged) if merged
        return Walk::NOT_ANSWERED unless keywords.empty? && known_hash?(hash)

        case [name, *arguments]
        in [:[]=, key, item] if known_key?(key) then write_hash_item(node, hash, key, item)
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

      # The keys or the values of +hash+ as an Array, one for the whole build, as what setup left in it is.
      def hash_items(node, hash, name)
        refuse_gained_keys!(node, hash, "`#{name}`")
        return changed_hash_values(node, hash) if name == :values && hash_changed?(hash)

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
        refuse_gained_keys!(node, hash, "`#{node.name}`")
        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `#{node.name}`") if jump
        # `select`, `filter` and `reject` hand the key and the value as two; `map` and `sum` hand
        # the pair.
        one_name = !HASH_FILTERS.include?(node.name) && parameter_names(block, taking_apart: true).size == 1
        answers = hash.each_key.map do |key|
          given = one_name ? [make_array(node, [key, taken(hash_item(node, hash, key))])] : [key, hash_item(node, hash, key)]
          taken(in_scope(block_locals(block, given)) { block.body && value(block.body) })
        end
        return hash_kept_by(node, hash, answers) if HASH_FILTERS.include?(node.name)
        return make_array(node, answers) if node.name == :map

        answers.reduce(0) { |total, answer| apply(node, total, :+, [settled(answer, node)], {}) }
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
        return hash[key] unless @places.played_field?(hash, key)

        @places.read_field(hash, key, place(node)).read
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

        raise Refused.at(place(node), "#{what} of a Hash that gains or loses a key while the game plays",
                         why: "The keys such a Hash holds are known only as the game plays.",
                         fix: "To fix this, ask the key you want with `key?`, or walk the Hash with `each`.")
      end

      # `fetch(key)` or `fetch(key, otherwise)` (+missing+ holds the fallback, or nothing): the
      # item, or the fallback or Ruby's KeyError where the Hash lacks the key, as the game plays
      # where it decides.
      def hash_fetch(node, hash, key, missing)
        flag = present_flag(node, hash, key)
        unless flag
          return hash_item(node, hash, key) if hash.key?(key)

          return missing.empty? ? @builder.stop_here!("#{place(node)}: key not found: #{key.inspect} (KeyError)") : missing.first
        end

        played_branch(node, truth(flag), [], wanted: true) do |held|
          next hash_item(node, hash, key) if held

          missing.empty? ? @builder.stop_here!("#{place(node)}: key not found: #{key.inspect} (KeyError)") : missing.first
        end
      end

      # The number of keys +hash+ holds: the ones setup made, less and plus one for each that the
      # game adds or deletes, as it plays.
      def hash_size(node, hash)
        optional = played_present_keys(hash)
        return hash.size if optional.empty?

        size = @builder.hidden_variable(:copy)
        size.store!((hash.keys - optional).size)
        optional.each do |key|
          truth(present_flag(node, hash, key)).open_branch
          size.store!(size + 1)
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

      # Calls on a Hash the game keeps that the console does not run, and what to write instead.
      HASH_CALLS_REFUSED = Ractor.make_shareable({
        delete: ["`delete` on a Hash the game keeps", "A Hash the game keeps cannot lose a key while the game plays.",
                 "To fix this, give the key a value that means none, such as 0 or nil."],
        :[]= => ["`[]=` at a key the game works out", "A Hash the game keeps is a set of named places, and a key the game works out names none.",
                 "To fix this, write each key as a Symbol or a number in the code, or keep the values in an Array and use a place."]
      })

      # Does a line of the game write an item of +hash+?
      def hash_changed?(hash) = hash.each_key.any? { |key| @places.played_field?(hash, key) }

      # `delete` of a key, or `[]=` at a key the game works out: a Hash the game keeps does not
      # take them.
      def refuse_hash_call!(node, name)
        what, why, fix = HASH_CALLS_REFUSED[name]
        raise Refused.at(place(node), what, why: why, fix: fix) if what
      end

      # `hash[key] = given`: the variable of the item at +key+ is given it. A key the Hash lacks would make it
      # longer, which a Hash the console keeps cannot.
      def write_hash_item(node, hash, key, given)
        site = @builder.hash_made_site(hash)
        unless site && made_hash_kept?(site)
          # A Hash the walk made itself, from a literal or `to_h`, lives only while its pass is
          # built: a key added to it is Ruby's own work, and costs the console nothing.
          return hash[key] = given if hash_made_in_walk?(hash) && !hash.frozen? && !played?(given) && key_found_by_value?(key) &&
                                      @played_depth.zero?
          return note_made_hash_written(node, hash, key, given, site) if site
        end

        refuse_not_built!(node, "A Hash item at a key that is not a Symbol or a whole number, written") unless key.instance_of?(Symbol) || key.instance_of?(Integer)
        refuse_not_built!(node, "A Hash that no local of setup holds, written") if @places.path_of(hash).nil?
        refuse_frozen!(node, hash)
        mark_key_present(node, hash, key) if !hash.key?(key) || @places.played_field?(hash, Places::HashPresent.new(key))
        assigned(@places.write_field(hash, key, place(node)).write(given, place(node)), given)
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
        unless hash.each_value.all? { |item| item.nil? || played?(item) || kept_as_room?(item) || [Numeric, Symbol, TrueClass, FalseClass].any? { |kind| item.is_a?(kind) } }
          refuse_not_built!(node, "A Hash made as the game plays, written, holding more than numbers and names")
        end
        @places.note_found(Places::MadeHashKey.new(site: site))
        given
      end

      # What a walk of +hash+ by +name+ goes round (Loops::Rounds), or nil where it is none.
      def hash_walk(node, name, hash, arguments)
        # A walk looks no key up, so a key of any kind is handed on.
        return nil unless WALKS.key?(name) && arguments.empty?

        pairs = hash.to_a
        added = played_present_keys(hash) - hash.keys
        refuse_walk_order!(node, added) if added.size > 1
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
        raise Refused.at(place(node), "A walk of a Hash that gains more than one key while the game plays (#{keys.map(&:inspect).join(', ')})",
                         why: "Ruby walks a Hash in the order its keys were added, and the game adds these as it plays.",
                         fix: "To fix this, write each key in the Hash in setup, with a value such as nil, or ask each key by name.")
      end

      # Is +node+ `map` or `sum` given a block, on +receiver+, a Hash setup made whose keys are
      # known?
      def hash_block_walk?(node, receiver, arguments, keywords)
        HASH_BLOCK_WALKS.include?(node.name) && node.block.is_a?(Prism::BlockNode) && arguments.empty? && keywords.empty? &&
          receiver.instance_of?(Hash) && known_hash?(receiver)
      end

      # Is +hash+ one whose items Ruby finds by a key alone, with nothing of the game's run?
      def known_hash?(hash) = hash.default_proc.nil? && (hash.compare_by_identity? || hash.each_key.all? { |key| known_key?(key) })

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
        played?(key) && WORKED_OUT_KEYS.include?(Kinds.of(key)) && hash.each_key.all? { |each| looked_up_key?(each) }
      end

      def looked_up_key?(key) = [Symbol, TrueClass, FalseClass, NilClass].any? { |kind| key.instance_of?(kind) } || word?(key)

      def word?(value) = value.instance_of?(Integer) && kept_in_word?(value)

      # The item of +hash+ at +key+, or what +missing+ holds where it has none: the Hash's default or `fetch`'s
      # fallback, or nothing, where Ruby's KeyError stops the game. Items of one kind a table holds, nil aside.
      def read_at_worked_out_key(node, hash, key, missing)
        refuse_not_built!(node, "An item of a Hash that the game changes, read at a key the game works out,") if hash_changed?(hash)

        slots = key_slots(hash, Kinds.of(key))
        return Walk::NOT_ANSWERED unless slots.items.none? { |item| played?(item) } && (data_items?(slots.items, missing) || table_items?([*slots.items, *missing]))

        return found_in_search(node, slots, key, missing.first) if searched_in_table?(slots, key) && missing.compact.one? && slots.items.none?(&:nil?)

        at = key_slot(node, slots, key)
        count = slots.keys.size
        return read_at_slot(node, slots.items, at, count, missing.first) unless missing.empty?

        message = "#{place(node)}: key not found (KeyError)"
        return @builder.stop_here!(message) if count.zero?

        stop_where(at >= count) { message }
        # An Array of objects is read by `[]` once the key is known to be there, which it has no `fetch` of.
        counted_below(at, count) { known_array_call(node, slots.items, data_items?(slots.items, missing) ? :[] : :fetch, [at], {}) }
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
        counted_below(at, count + 1) { known_array_call(node, items, otherwise.nil? ? :[] : :fetch, given, {}) }
      end

      # Does +hash+ hold +key+, a key the game works out?
      def worked_out_key_held(node, hash, key)
        slots = key_slots(hash, Kinds.of(key))
        at = key_slot(node, slots, key)
        at.is_a?(Integer) ? false : at != slots.keys.size
      end

      # What the block gives, where the walk knows +at+ is 0 or more and below +count+.
      def counted_below(at, count, &)
        return yield unless at.handle? && @builder.place_below(at).nil?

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

      # The slot of +key+ in +slots+: its place among the keys, or their count where it is none of them. A key of
      # a kind the Hash holds none of is at slot 0 of none.
      def key_slot(node, slots, key)
        keys = slots.keys
        if keys.empty?
          unused_until_asked(key.is_a?(Kinds::State) ? key.handle : key)
          return 0
        end
        return flag_slot(keys, key) if Kinds.of(key) == :flag
        return run_slot(keys, key) if key.is_a?(DSL::Value) && keys.last - keys.first == keys.size - 1

        searched_slot(node, keys, key)
      end

      # A slot from the key less the first of +keys+, a run of whole numbers.
      def run_slot(keys, key)
        below = @builder.place_below(key)
        return key if keys.first.zero? && below && below <= keys.size + 1

        at = @builder.hidden_variable(:copy)
        at.store!(keys.first.zero? ? key : key - keys.first)
        ((at < 0) | (at >= keys.size)).open_branch # rubocop:disable Style/NumericPredicate -- the game's test
        at.store!(keys.size)
        @builder.close_branch
        at
      end

      # The slot of a flag among +keys+, true and false.
      def flag_slot(keys, key)
        at = @builder.hidden_variable(:copy)
        at.store!(keys.index(false) || keys.size)
        truth(key).open_branch
        at.store!(keys.index(true) || keys.size)
        @builder.close_branch
        at
      end

      # The slot of +key+ found by comparing it with each of +keys+, or with each entry of a table of them.
      def searched_slot(node, keys, key)
        number = stepped_place(key.is_a?(Kinds::State) ? key.handle : key)
        at = @builder.hidden_variable(:copy)
        at.store!(keys.size)
        if keys.size > MOST_KEYS_TESTED
          search_table(node, keys, number) { |each| at.store!(each) }
        else
          keys.each_with_index { |each, slot| slot_where(number == key_number(node, each), at, slot) }
        end
        at
      end

      # Are the keys of +slots+ that +key+ is looked up among found by a search of a table?
      def searched_in_table?(slots, key)
        keys = slots.keys
        keys.size > MOST_KEYS_TESTED && Kinds.of(key) != :flag && !(key.is_a?(DSL::Value) && keys.last - keys.first == keys.size - 1)
      end

      # The item of +slots+ at +key+, or +otherwise+, read in the round of the search that finds the key: one
      # test a round, and the read where it holds, as a game of the console's own walks a table of pairs.
      def found_in_search(node, slots, key, otherwise)
        number = stepped_place(key.is_a?(Kinds::State) ? key.handle : key)
        found = Kinds::Variable.made(@builder, :looked_up, otherwise, place(node))
        search_table(node, slots.keys, number) do |each|
          found.write(counted_below(each, slots.keys.size) { known_array_call(node, slots.items, :[], [each], {}) }, place(node))
        end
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
        at.store!(slot)
        @builder.close_branch
      end
    end
  end
end
