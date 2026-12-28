# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The places that hold one of several Arrays, and the rooms those Arrays are in (ArrayPool).
    #
    # ### Which places
    #
    # A place given a second Array, or nil beside one, and an Array that a loop the game runs makes and a name keeps past
    # the round, cannot be a list of its own that every line names. A build notes each Array given to each place
    # (#note_given) and which place's Array went into which (#note_flow), and both are read when it ends (#decide!), whatever
    # order the lines were walked in. The game is built again knowing the places and what each may hold
    # (Places::ArrayPlace, Places::ArrayMember).
    #
    # ### One pool for all that meet
    #
    # Every Array that one place may hold is in one pool, and so is every Array of a place that shares one of them. So a place
    # is one number, where its Array's row starts, and reading through it is the read of a list at that number and the
    # item's place, whichever Array it is.
    #
    # Method: points-to analysis, by inclusion as Andersen's, then one pool for every Array a place
    # may share, as Steensgaard's analysis joins them (docs/research/ruby-compiler-prior-art.md, 3).
    class ArrayPools
      # A member of a pool: an Array per-frame code makes, by its site (MadeArray), or one setup made, by its path.
      Made = Data.define(:site)
      Setup = Data.define(:path)

      # A name given an Array of +held+ (a member, or the place it was read from), +depth+ loops the game runs being
      # open where its scope began. +name+ tells it from others, and it is +alone+ where nothing else can hold what
      # the line that makes the Array puts there.
      Kept = Data.define(:depth, :held, :name, :alone)

      def initialize(builder, places)
        @builder = builder
        @places = places
        @given = Hash.new { |hash, site| hash[site] = [] }
        @flows = Hash.new { |hash, site| hash[site] = [] }
        @undecided = []
        @counted = []
        @kept = []
        @replacing = []
        @replaced_in_walk = []
        @replaced_in = {}
        @called_in_walk = []
        @walking = 0
        @depths = Hash.new(0)
        @words = {}
        @pools = nil
        @stand_ins = {}
      end

      # Does the place at +site+ hold one of several Arrays, as far as the builds before found?
      def place?(site) = !site.nil? && place_members.key?(site)

      # The pool that what the place at +site+ holds is in, or nil.
      def pool_of_place(site) = place?(site) ? pool_of(place_members.fetch(site).first) : nil

      # The pool +member+ is in, or nil.
      def pool_of(member) = all_pools.find { |pool| pool.members.include?(member) }

      def all_pools
        @pools ||= groups.map { |members| ArrayPool.new(self, @builder, @places, members, places: places_of(members)) }
      end

      # Is each Array that +member+, made in per-frame code, gives a row of its own for as long as it lives?
      def outlives?(member) = @places.known?(Places::ArrayOutlives.new(member: member))

      # The member +value+, an Array as the walk holds one, is, or nil for one read from a place that holds several.
      def member_of(value, place)
        case value
        when PooledArray then value.member
        when MadeArrayRoom then Made.new(site: value.record.site)
        when ArrayRoom then Setup.new(path: @places.path_of(value.array))
        else
          record = @builder.made_arrays.record_of(value)
          return Made.new(site: record.site) if record

          path = value.instance_of?(Array) ? @places.path_of(value) : nil
          path ? Setup.new(path: path) : raise(Refused.not_built_yet(place, "#{@builder.made_arrays.unreached_words(value)}, in a place that holds several,"))
        end
      end

      # +value+, an Array or what may be nil, is given to the place at +site+.
      def note_given(site, value, place)
        return if value.nil?

        source = value.is_a?(Kinds::OrNil) ? value.source : (value.source if value.is_a?(PooledArray))
        return note_flow(site, source) if source

        member = member_of(value, place)
        @given[site] << member unless @given[site].include?(member)
      end

      def note_flow(site, from) = @flows[site].include?(from) || site == from || @flows[site] << from

      # The place at +site+ holds several Arrays from the next build on.
      def note_undecided(site) = @undecided << site

      # The place at +site+ lasts past the pass.
      def note_counted(site) = @counted << site

      # +record+ (MadeArray) was made here.
      def note_made(record)
        member = Made.new(site: record.site)
        @words[member] = record.words
        @depths[member] = [@depths[member], record.depth].max
      end

      # How a message names the Array +member+, one that per-frame code makes, between backticks.
      def words_of(member) = @words.fetch(member, member.site[2].to_s)

      # +value+, an Array, is kept by a name (Kept).
      def note_kept(value, depth:, name:, alone:, place:)
        held = (value.source if value.is_a?(PooledArray)) || member_of(value, place)
        @kept << Kept.new(depth: depth, held: held, name: name, alone: alone)
      end

      # What the place at +site+ is read as in a build that does not know it yet: an Array of +kind+, its size unknown. That
      # build is thrown away, and the game built again.
      def stand_in(kind, site)
        pool = @stand_ins[kind] ||= ArrayPool.new(self, @builder, @places, [], places: [], kind: kind || :number)
        PooledArray.new(pool, 0, source: site)
      end

      # The Array made at +site+ is given to a local in place of the one it held, from known items. Where a walk is open, the walk
      # may still hold the old one, so the new one is not made in its row.
      def note_replacing(site, routine)
        member = Made.new(site: site)
        @replacing << member
        @replaced_in[member] = routine
        @replaced_in_walk << member if @walking.positive?
      end

      # A `call` of the routines +to+ (names, or RoutineCalls' ANY_ROUTINE) is written while a walk is open: the routine runs inside it.
      def note_call_in_walk(to)
        @called_in_walk.concat(Array(to)) if @walking.positive?
      end

      # Runs the block, which plays a walk of what a call is made on: a block given to `xs.each` goes on over the Array that
      # `xs` held when it began, whatever `xs` is given while it runs, in the block or in a routine it calls.
      def while_walking
        @walking += 1
        yield
      ensure
        @walking -= 1
      end

      # What this build found, for the next.
      def decide!
        sites = [*@given.keys, *@flows.keys].uniq
        sites.each do |site|
          next unless place?(site) || @undecided.include?(site)

          @places.note_found(Places::ArrayPlace.new(site: site, counted: @counted.include?(site)))
          held_at(site).each { |member| note_member(site, member) }
        end
        note_outliving
        note_replaced
      end

      # Is each Array that +member+, made in per-frame code, in the row of the one its name held before? Then nothing else held that
      # one: no pass local was given it (Kept), and no place but the one it is made for may hold what is made here.
      def replaced?(member) = @places.known?(Places::ArrayReplaced.new(member: member))

      # The kind of the items of +array+, as the walk holds it, where a build knows one.
      def self.kind_of(builder, array)
        return array.kind if array.is_a?(ArrayRoom)

        items = array.is_a?(Walk::PlayedArray) ? array.items.map { |item| item.is_a?(Order::Taken) ? item.value : item } : array
        item = items.find { |each| !each.nil? }
        item.is_a?(Kinds::OrNil) ? item.kind : Kinds.of(item)
      end

      # Refuses +array+, as the walk holds it, where its items are no numbers of one kind, which a place that holds several keeps.
      def self.refuse_unkept_items!(builder, array, place)
        items = array.is_a?(Walk::PlayedArray) ? array.items.map { |item| item.is_a?(Order::Taken) ? item.value : item } : (array if array.instance_of?(Array))
        return if items.nil?

        kinds = items.compact.map { |item| item.is_a?(Kinds::OrNil) ? item.kind : Kinds.of(item) }.uniq
        return if kinds.size < 2 && kinds.all? { |kind| ArrayRoom::KINDS.key?(kind) }

        unkept = kinds.find { |kind| !ArrayRoom::KINDS.key?(kind) }
        words = kinds.index(nil) ? Kinds::Variable.class_words(items.compact.find { |item| Kinds.of(item).nil? && !item.is_a?(Kinds::OrNil) }) : nil
        words ||= unkept ? Kinds::Variable::KIND_WORDS.fetch(unkept, "values") : mixed_kind_words(kinds)
        raise Refused.not_built_yet(place, "An Array that holds #{words}, in a place that holds several Arrays,")
      end

      # What an Array holds whose items are of +kinds+, two or more of those a place can keep.
      def self.mixed_kind_words(kinds)
        *others, last = ArrayRoom::KINDS.values_at(*ArrayRoom::KINDS.keys.select { |kind| kinds.include?(kind) })
        "#{others.join(", ")} and #{last}"
      end
      private_class_method :mixed_kind_words

      # A build that settles took no place for what it is not.
      def refuse_undecided!
        left = @undecided.uniq.reject { |site| place?(site) }
        raise IR::InvariantError, "a build settled that did not know the place #{left.first.inspect} holds several Arrays" if left.any?
        raise IR::InvariantError, "a build settled in which a place known to hold several Arrays was given another" if @stand_ins.any?
      end

      # All that the place at +site+ may hold, through any number of places.
      def held_at(site, seen = {})
        return [] if seen.key?(site)

        seen[site] = true
        [*place_members.fetch(site, []), *@given.fetch(site, []), *@flows.fetch(site, []).flat_map { |from| held_at(from, seen) }].uniq
      end

      private

      # The Arrays made from known items in place of the one a name held, where nothing else can hold the old one, so it is gone
      # when they are made. Each Array the name may hold, the new one and every one it replaces, must be held by that name alone:
      # by no other place that holds several (@given, @flows), by no name of a pass (@kept), and, for one setup made, by no other
      # local, part's field or item of setup's (Places#times_held_by_setup). Where one is unknown to this proof, the old Array
      # may live on in a part, a Struct or a list of lists, so the new one is not made in its row.
      def note_replaced
        sites = [*@given.keys, *@flows.keys].uniq
        @replacing.uniq.each do |member|
          holders = sites.select { |site| held_at(site).include?(member) }
          next unless holders.one?

          row_holders = held_at(holders.first)
          next if row_holders.any? { |held| @replaced_in_walk.include?(held) || run_inside_walk?(@replaced_in[held]) }
          next unless row_holders.all? { |held| held_by_its_name_alone?(held, sites) }

          @places.note_found(Places::ArrayReplaced.new(member: member))
        end
      end

      # Does a walk reach the routine +name+ (nil: a line outside any) by a `call`, through any chain of calls?
      def run_inside_walk?(name)
        return false if name.nil?

        edges = Hash.new { |hash, from| hash[from] = [] }
        @builder.routine_calls.each { |each_call| edges[each_call.from].concat(Array(each_call.to)) if each_call.from }
        reached = []
        queue = @called_in_walk.dup
        until queue.empty?
          each = queue.shift
          return true if each == PerFrameVerbs::ANY_ROUTINE || each == name

          queue.concat(edges[each]) unless reached.include?(each)
          reached << each
        end
        false
      end

      # Is the Array +held+ held by one place that holds several, no name of a pass, and, where setup made it, no other place?
      def held_by_its_name_alone?(held, sites)
        return false if @kept.any? { |kept| kept.held == held || held_at(kept.held).include?(held) }
        return false unless sites.one? { |site| held_at(site).include?(held) }

        !held.is_a?(Setup) || @places.times_held_by_setup(held.path) == 1
      end

      def note_member(site, member)
        @places.note_found(Places::ArrayMember.new(site: site, member: member))
        @places.note_found(Places::ArrayKey.new(path: member.path)) if member.is_a?(Setup)
      end

      # Each Array made in a loop that a name keeps past the round (Walk#note_array_kept).
      def note_outliving
        by_member = Hash.new { |hash, member| hash[member] = [] }
        @kept.each do |kept|
          members = kept.held.is_a?(Made) || kept.held.is_a?(Setup) ? [kept.held] : held_at(kept.held)
          members.grep(Made).each { |member| by_member[member] << kept if kept.depth < @depths.fetch(member, 0) }
        end
        by_member.each do |member, names|
          next if names.map(&:name).uniq.one? && names.all?(&:alone)

          @places.note_found(Places::ArrayOutlives.new(member: member))
        end
      end

      # Each place that holds several, and the members each may hold, as far as the builds before found.
      def place_members
        @place_members ||= @places.known_of(Places::ArrayPlace).to_h { |key| [key.site, members_at(key.site)] }.reject { |_, members| members.empty? }
      end

      def members_at(site) = @places.known_of(Places::ArrayMember).select { |key| key.site == site }.map(&:member)

      # The members of each pool: those that share a place, through any number of places.
      def groups
        found = place_members.values.map(&:dup)
        found.concat(@places.known_of(Places::ArrayOutlives).map { |key| [key.member] })
        merged = []
        found.each do |members|
          shared, apart = merged.partition { |group| group.any? { |each| members.include?(each) } }
          merged = [*apart, [*shared.flatten, *members].uniq]
        end
        merged
      end

      def places_of(members) = place_members.select { |_, held| held.any? { |member| members.include?(member) } }.keys.map { |site| place_key(site) }

      def place_key(site) = @places.known_of(Places::ArrayPlace).select { |key| key.site == site }.max_by { |key| key.counted ? 1 : 0 }
    end

    # The room of the Arrays that some places may hold any of: rows of one list, all of one length, a row for each Array.
    #
    # An Array that setup made has a row of its own for the whole game, and so has one that per-frame code makes where nothing
    # can keep it past the round or the pass that makes it: the row is filled again where the line runs.
    #
    # An Array that outlives what made it, kept in a place that lasts past the pass or by a name outside the loop, takes
    # a row that no Array the game can reach is in (RowLiveness). There are as many rows as that can ever need, so no line
    # finds none.
    class ArrayPool
      # The kind of a row's items, and whose rows they are.
      attr_reader :members, :kind

      # What ArrayRoom calls the Array in what it notes of it (NilAnswers).
      attr_reader :token

      # Each line that adds an item, and each statement that makes an Array.
      attr_reader :pushes, :makings

      # Each line that adds the items an Array is made with, where only the game knows how many.
      attr_reader :fills

      # A search for a free row: the variable +found+ it sets, and the +statement+ it is.
      Search = Data.define(:found, :statement)

      # Each search for a free row, and each variable that holds where a row starts, with whether it lasts past the pass.
      attr_reader :searches, :roots

      attr_reader :list

      # +places+ are those that may hold one (Places::ArrayPlace).
      def initialize(pools, builder, places_known, members, places:, kind: nil)
        @pools = pools
        @builder = builder
        @known = places_known
        # In one order, whichever line a build met first.
        @members = members.sort_by(&:inspect)
        @places = places
        @token = []
        @pushes = []
        @makings = []
        @fills = []
        @memory_asks = []
        @full_stops = []
        @searches = []
        @roots = {}
        @rows_needed = 0
        @setup_rows = {}.compare_by_identity
        @rows_met = 0
        @starts = []
        @or_nil = members.any? { |member| @builder.or_nil?(item_site(member)) }
        @one_row = one_row_of?(members)
        @kind = kind || kind_known
        @kind ||= :number if @or_nil
        @sized = members.empty? || members.any? { |member| @known.known?(Places::ArraySizeKey.new(path: path_of(member))) }
        read_sizes
        declare
      end

      def path_of(member) = member.is_a?(ArrayPools::Setup) ? member.path : member.site

      def item_site(member) = [:array_item, path_of(member)].freeze

      def or_nil? = @or_nil

      # An Array of true or false and whole numbers is an ArrayRoom alone (ArrayRoom#mixed?).
      def mixed? = false
      def words? = false
      def handles? = false
      def mixes_with?(_value) = false

      # Is each Array in the one row, so a name's number never changes?
      def one_row? = @one_row

      # An item may be nil.
      def note_or_nil!
        raise Refused.not_built_yet(place, "An Array of #{ArrayRoom::KINDS.fetch(@kind)} that is given nil, in a place that holds several,") if ArrayRoom::NAMED_KINDS.include?(@kind)

        @builder.note_or_nil(item_site(@members.first)) if @members.any?
        @or_nil = true
        @kind ||= :number
      end

      def kind_proven? = !@kind.nil?

      def learn_kind(kind)
        @kind = kind
      end

      # What its Arrays are known by (ArrayRoom#known_by).
      def known_by = @members.any? ? path_of(@members.first) : [:stand_in].freeze

      # An Array of it, for what is asked of them all.
      def stand_for_all = PooledArray.new(self, 0)

      # The number of items every Array has, where none changes how many it holds and all have as many, or nil. No line
      # met so far gives an Array of no kind an item.
      def known_size
        return 0 if @kind.nil?

        @sized ? nil : @known_size
      end

      def note_sized!
        @known.note_found(Places::ArraySizeKey.new(path: path_of(@members.first))) if @members.any?
        @sized = true
      end

      attr_reader :builder

      # How a message names its Arrays.
      def written = names.first(3).join("` or `")

      # The names the game has for the Arrays, setup's first.
      def names
        setup, made = @members.partition { |member| member.is_a?(ArrayPools::Setup) }
        [*setup.map { |member| @known.written_place(member.path) }, *made.map { |member| @pools.words_of(member) }].uniq
      end

      # What each of its Arrays that was given `fast:` asks of the memory (ArrayMemory).
      def memory_asks = @memory_asks

      private def note_memory_ask(given, name)
        @memory_asks << ArrayMemory::Ask.new(given: given, name: name) unless given.fast.nil?
      end

      # A line that needs it, or the words for an Array of setup's.
      def place = (made = @members.grep(ArrayPools::Made).first) ? made.site[2] : "The Array `#{written}`"

      # Is one of its Arrays frozen, as setup left it?
      def any_frozen? = @members.grep(ArrayPools::Setup).any? { |member| @known.part_at(member.path).then { |array| array.is_a?(Array) && array.frozen? } }

      # A line changes an Array of it, at +place+.
      def note_changed(place) = @changed_at ||= place

      # --- where things are in a row ---

      # A row starts with its items, so that one is read where the row starts and its own place say. After them is how many
      # there are, and what says which items are nil.
      def size_place(base) = base + @capacity
      def absent_place(base, at) = row_place(base, @capacity + AFTER_ITEMS, at)
      def item_place(base, at) = row_place(base, 0, at)

      # The numbers after a row's items, before what says which are nil.
      AFTER_ITEMS = 1

      attr_reader :capacity

      def stride = AFTER_ITEMS + (@capacity * (@or_nil ? 2 : 1))

      # The bytes a number in a row takes.
      ITEM_BYTES = 4

      def memory_bytes = rows * stride * ITEM_BYTES

      def rows = @static_rows + @taken_rows

      def list_names = [@list.name]

      # The list read as items, which may be fractions, and as plain numbers.
      def items = @kind == :fraction ? (@fractions ||= DSL::List.new(@builder, @list.name, fraction_bits: DSL::Fraction::DEFAULT_BITS)) : @list

      # --- rows ---

      # The Array +array+ that setup made, at +path+, in its row from power-on.
      def setup_row(array, path, place)
        @setup_rows.fetch(array) do
          base = next_static_row
          kinds = array.compact.map { |item| ArrayRoom.kind_of_item(item) }.uniq
          refuse_setup_items!(array, path, kinds, place)
          if @kind.nil? && kinds.any?
            @kind = kinds.first
            # Lines walked before took its Arrays as empty.
            @known.note_found(Places::ArrayKindKey.new(path: known_by, kind: @kind))
          end
          note_or_nil! if array.any?(&:nil?) && !@or_nil
          settings = @builder.compiled_array_settings(array)
          note_start(ArrayPools::Setup.new(path: path), array.size, settings.capacity)
          note_memory_ask(settings, @known.written_place(path))
          @builder.record_at_boot { write_start(base, array) }
          @setup_rows[array] = PooledArray.new(self, base, member: ArrayPools::Setup.new(path: path))
        end
      end

      # The Array of +record+ (MadeArray), made here holding +items+, or nothing yet where they are nil.
      def made_row(record, items)
        member = ArrayPools::Made.new(site: record.site)
        base = takes_row?(member) ? take_row! : next_static_row
        note_start(member, record.items&.size, record.settings.capacity, multiple_of: record.settings.multiple_of)
        note_memory_ask(record.settings, @pools.words_of(member))
        array = PooledArray.new(self, base, member: member, record: record)
        array.replace(items)
        @makings << @builder.statement_mark.last
        array
      end

      # Does each Array of +member+ take a row as it is made?
      def takes_row?(member) = !@pools.replaced?(member) && (@pools.outlives?(member) || @places.any? { |key| key.counted && @pools.held_at(key.site).include?(member) })

      # The variable named +name+ holds where a row of the pool starts; it +lasts+ past the pass, or does not.
      def note_root(name, lasts: false) = @roots[name] = lasts || @roots.fetch(name, false)

      # The game stops at +stop+ where an Array is full, at +place+, where the line that makes it, +making+, or any other adds an item. Its
      # words name every Array, which are known once every line is recorded.
      def note_full_stop(stop, place, making) = @full_stops << [stop, place, making]

      def set_full_messages
        @full_stops.each { |stop, place, making| stop.set_operand(:message, ArrayRoom.full_message(place, "`#{written}`", @capacity, written: making, making: !making.nil?)) }
      end

      # How many rows the Arrays that take one need (RowLiveness).
      def note_rows_taken(rows) = @rows_needed = rows

      # Is a row of this pool taken as an Array is made?
      def taking? = @members.grep(ArrayPools::Made).any? { |member| takes_row?(member) }

      # --- sizes ---

      # What the game's lines need, once all are recorded: the room of a row and how many there are. Where this build had
      # others, the next has these.
      def note_sizes(growth)
        set_full_messages
        return if @members.empty?

        raise Refused.not_built_yet(@changed_at, "A change to an Array where it may be a frozen one, in a place that holds several,") if @changed_at && any_frozen?

        added = @pushes.empty? ? 0 : growth.most_added_to_pool(self)
        persists = @places.any?(&:counted) || @setup_rows.any?
        added = nil if persists && @pushes.any?
        filled = growth.most_filled(self)
        added = nil if filled.nil?
        most = [*@starts.map(&:size), filled || 0].max || 0
        # A `flat_map` of an Array of this pool, or of one sized from it, asks a multiple of the
        # room being worked out here. Counted as room asked for, it would be bigger in every build,
        # with no end. So the pool takes the multiple once, of the room the rest ask.
        circular, asked = @starts.partition { |start| start.multiple_of && sized_from_own_room?(start.multiple_of.pool) }
        given = asked.filter_map(&:capacity).max
        @guessed = added.nil? && given.nil?
        capacity = [given || (added ? most + added : [ArrayRoom::DEFAULT_ROOM, most].max), most, 1].max
        capacity *= circular.map { |start| start.multiple_of.times }.max || 1
        size = Places::ArrayPoolSize.new(members: @members, capacity: capacity, static_rows: @rows_met, taken_rows: @rows_needed,
                                         generation: @size_used&.generation || 0, grown: 0, lines: growth.lines_that_add)
        size = size.grown_from(@size_used) if @size_used
        # The count of lines alone is no reason for another build.
        @known.note_found(size.with(generation: size.generation + 1)) unless @size_used && size.with(lines: @size_used.lines) == @size_used
      end

      def guessed? = @guessed && (@pushes.any? || @fills.any?)

      # The pools whose room an Array of this one asks a multiple of.
      def multiplied_pools = @starts.filter_map { |start| start.multiple_of&.pool }

      # Is the room of +pool+ worked out from this one's, straight or by way of others? Its own
      # is, too. +seen+ are the pools asked of already.
      def sized_from_own_room?(pool, seen = [])
        return true if pool.equal?(self)
        return false if seen.include?(pool)

        seen << pool
        pool.multiplied_pools.any? { |each| sized_from_own_room?(each, seen) }
      end

      private

      def kind_known
        kinds = @members.map do |member|
          @known.array_kind_learnt(path_of(member)) || (member.is_a?(ArrayPools::Setup) ? setup_kind(member) : nil)
        end
        kinds.compact.first
      end

      def setup_kind(member)
        array = @known.part_at(member.path)
        array.is_a?(Array) ? ArrayRoom.kind_of_item(array.compact.first) : nil
      end

      # The sizes the builds before settled for these members, or a start to build with.
      def read_sizes
        key = @size_used = @known.known_of(Places::ArrayPoolSize).select { |each| each.members == @members }.max_by(&:generation)
        @capacity = key ? key.capacity : ArrayRoom::DEFAULT_ROOM
        @static_rows = key ? key.static_rows : 1
        @taken_rows = key ? key.taken_rows : 1
        sizes = @members.map { |member| @known.known_of(Places::ArrayStart).select { |each| each.member == member }.map(&:size) }
        @known_size = sizes.all?(&:one?) && sizes.flatten.uniq.one? ? sizes.flatten.first : nil
      end

      def declare
        @builder.record_at_boot do
          name = @builder.compiled_array_name(:array_rows, @token, "the Arrays `#{written}`")
          @list = @builder.declare_list(name, capacity: [rows * stride, 1].max, full_of: 0)
        end
      end

      # The place +offset+ and +at+ after +base+, where a row starts.
      def row_place(base, offset, at)
        return base + (offset + at) if at.is_a?(Integer)

        start = offset.zero? ? base : base + offset
        start.is_a?(Integer) && start.zero? ? at : start + at
      end

      def next_static_row
        if @one_row
          @rows_met = 1
          return 0
        end

        base = @rows_met * stride
        @rows_met += 1
        base
      end

      # Is every Array of the pool in the one row, from power-on? So it is where one name holds each Array in turn, each given
      # in place of the last, made from known items, with nothing else holding any (ArrayPools#note_replaced), and setup left at
      # most one. The name is then the same number whichever Array it holds, and reads as a list's items do.
      def one_row_of?(members)
        made, setup = members.partition { |member| member.is_a?(ArrayPools::Made) }
        !@or_nil && @places.one? && setup.size <= 1 && made.any? && made.all? { |member| @pools.replaced?(member) }
      end

      # How one Array of the pool starts: its items, none where only the game knows how many, the
      # room asked for it or nil, and the PoolMultiple that room was worked out as, or nil.
      Start = Data.define(:size, :capacity, :multiple_of)

      # +size+ is how many items the Array of +member+ starts with, nil where only the game knows,
      # +capacity+ the room its `Array.new` was given, or nil, and +multiple_of+ its PoolMultiple.
      def note_start(member, size, capacity, multiple_of: nil)
        @starts << Start.new(size: size || 0, capacity: capacity, multiple_of: multiple_of)
        @known.note_found(Places::ArrayStart.new(member: member, size: size)) if @members.include?(member)
      end

      def refuse_setup_items!(array, path, kinds, place)
        written = @known.written_place(path)
        settings = @builder.compiled_array_settings(array)
        raise Refused.not_built_yet(place, "The Array `#{written}`, with `width: :#{settings.width}`, in a place that holds several,") unless settings.width == :word
        return if kinds.empty? || (kinds.one? && kinds.first && [nil, kinds.first].include?(@kind))

        raise Refused.not_built_yet(place, "The Array `#{written}`, in a place that holds several Arrays that are not all of one kind of item (whole numbers, fractions, true or false, or Symbols),")
      end

      def write_start(base, array)
        @list[size_place(base)] = array.size
        array.each_with_index do |item, at|
          items[item_place(base, at)] = ArrayRoom.number_of(@builder, item, place) unless item.nil?
          @list[absent_place(base, at)] = item.nil? ? 1 : 0 if @or_nil
        end
      end

      # A row that no Array the game can reach is in, taken for one made here: where it starts, a variable the game sets
      # here. Which variables hold those is known once every line is recorded (RowLiveness#complete_searches).
      def take_row!
        found = @builder.hidden_variable(:copy)
        note_root(found.name)
        found.write_value(@static_rows * stride)
        @builder.repeat(1, stop_when: found >= 0) { found.write_increase(stride) }
        @searches << Search.new(found: found.name, statement: @builder.statement_mark.last)
        found
      end
    end

    # An Array in a row of a pool: +base+ is where the row starts, known or a number the game works out, and everything an
    # ArrayRoom is asked is answered from the row.
    class PooledArray < ArrayRoom
      attr_reader :pool, :member, :record, :base

      # The place it was read from (ArrayPools#note_flow), and what reads a base that Order took.
      attr_accessor :source, :settle_base

      def initialize(pool, base, member: nil, record: nil, source: nil) # rubocop:disable Lint/MissingSuper -- its items are the pool's
        @pool = pool
        @base = base
        @member = member
        @record = record
        @source = source
        @settle_base = nil
        @builder = pool.builder
      end

      # The same Array, where its row starts held as +base+ (a value Order took).
      def with_base(base) = PooledArray.new(@pool, base, member: @member, record: @record, source: @source)

      # Where the row starts, read now.
      def start = @settle_base ? @settle_base.call(@base) : @base

      def array = @pool.token
      def known_by = @pool.known_by
      def written = @pool.written
      def place = @pool.place
      def kind = @pool.kind
      def or_nil? = @pool.or_nil?
      def mixed? = false
      def words? = false
      def handles? = false
      def mixes_with?(_value) = false
      def empty_for_good? = @pool.kind.nil?
      def known_size = @pool.known_size
      def capacity = @pool.capacity
      def pool_multiple = ArraySettings::PoolMultiple.new(pool: @pool, times: 1)
      def guessed? = false
      def list_names = @pool.list_names
      def note_sized! = @pool.note_sized!
      def kind_proven? = @pool.kind_proven?
      def holds?(kind) = @pool.kind.nil? ? KINDS.key?(kind) : kind == @pool.kind
      def note_or_nil! = @pool.or_nil? || @pool.note_or_nil!

      def learn_kind(kind)
        @pool.learn_kind(kind)
        false
      end

      def size = known_size || size_kept

      def read(at)
        return item_of(read_number(at).tap { |item| @builder.nil_answers.note_array_read(item, array) }) unless or_nil?

        absent = absent_at(at).tap(&:discard!)
        Kinds::OrNil.new(kind, read_number(at).tap(&:discard!), absent: absent)
      end

      def read_number(at) = @pool.items[item_at(at)]
      def absent_at(at) = @pool.list[absent_place(at)]

      def write(at, value)
        @pool.list[absent_place(at)] = absent_number(value) if or_nil?
        @pool.items[item_at(at)] = number_of(value) unless value.nil?
      end

      def push(value, place = nil, making: false)
        at = stepped(size_kept)
        (at >= capacity).open_branch
        @builder.record_stop("", checked: true)
        @pool.note_full_stop(@builder.statement_mark.last, place, making ? @record.written : nil)
        @builder.close_branch
        write(at, value)
        set_size(at + 1)
        (making ? @pool.fills : @pool.pushes) << @builder.statement_mark.last
      end

      def remove_end!(from)
        left = stepped(size - 1)
        if from == :front
          @builder.repeat(left) { |at| move_item(at, at + 1) }
        end
        set_size(left)
      end

      def clear = set_size(0)

      # The first +count+ items alone, where +count+ is no more than it holds.
      def truncate(count) = set_size(count)

      def sorts_by_list? = false

      def put_number(at, number)
        @pool.items[item_at(at)] = number
      end

      def move_item(to, from)
        @pool.list[absent_place(to)] = absent_at(from) if or_nil?
        @pool.items[item_at(to)] = read_number(from)
      end

      def compact!
        kept = @builder.hidden_variable(:copy)
        kept.write_value(0)
        @builder.repeat(size) do |at|
          (!nil_at(at)).open_branch
          move_item(kept, at)
          kept.write_increase(1)
          @builder.close_branch
        end
        set_size(kept)
      end

      # The Array made here, holding +items+, or nothing.
      def replace(items)
        items = (items || []).map { |item| apart_from_rows(item) }
        set_size(items.size) unless known_size
        return if empty_for_good?

        items.each_with_index { |item, at| write(at, item) }
      end

      def any_nil? = any? { |at| nil_at(at) }
      def any_number? = any? { |at| !nil_at(at) }

      def any_equal(value)
        wanted = stepped(number_of(value))
        any? { |at| or_nil? ? (absent_at(at) == 0) & (read_number(at) == wanted) : read_number(at) == wanted } # rubocop:disable Style/NumericPredicate -- the game's test
      end

      def include?(value) = any_equal(value)

      def sum
        total = @builder.hidden_variable(:copy, like: zero.is_a?(Float) ? zero : nil)
        total.write_value(zero)
        @builder.repeat(size) { |at| total.write_value(total + read_number(at)) }
        total
      end

      def extreme(name)
        best = @builder.hidden_variable(:copy, like: zero.is_a?(Float) ? zero : nil)
        best.write_value(read_number(0))
        @builder.repeat(size) do |at|
          item = read_number(at)
          (name == :max ? item > best : item < best).open_branch
          best.write_value(item)
          @builder.close_branch
        end
        best
      end

      # A test of whether +other+, an Array of the pool too, is this one.
      def same_row(other) = DSL::Condition.new(@builder, IR::Build.binop(:==, DSL::Value.node_for(start), DSL::Value.node_for(other.start)))

      # +item+, kept in a variable where it is worked out from the pool's items.
      def apart_from_rows(item)
        case item
        when Kinds::OrNil then Kinds::OrNil.new(item.kind, apart_from_rows(item.handle), absent: apart_from_rows(item.absent))
        when DSL::Value then item.node.walk.any? { |part| part.kind == :list_get && list_names.include?(part.name) } ? stepped(item) : item
        else item
        end
      end

      alias apart_from_items apart_from_rows

      private

      def zero = kind == :fraction ? 0.0 : 0

      def size_kept = @pool.list[@pool.size_place(start)]
      def set_size(size) = @pool.list[@pool.size_place(start)] = size
      def item_at(at) = @pool.item_place(start, at)
      def absent_place(at) = @pool.absent_place(start, at)

      # A test of whether the block's test holds at any item's place.
      def any?
        found = @builder.hidden_variable(:copy)
        found.write_value(0)
        @builder.repeat(size, stop_when: found == 1) do |at|
          yield(at).open_branch
          found.write_value(1)
          @builder.close_branch
        end
        found == 1
      end
    end

    module Kinds
      # A place that holds one of several Arrays, or nil where it may: where the row of the Array starts (ArrayPool). A place
      # that lasts past the pass (+counted+) keeps its row from one to the next.
      class ArrayReference < Variable
        # A local of the pass, or a test's answer, holding +value+, a pool's Array, or nil where it may be.
        def self.made(builder, name, value, place, site)
          pool = builder.array_pools.pool_of_place(site) || pool_of(value)
          new(builder, name, site, pool, counted: false, or_nil: value.is_a?(OrNil)).write(value, place)
        end

        # The place setup left holding +start+, an Array or nil.
        def self.started(builder, name, start, place, site)
          builder.array_pools.note_counted(site)
          pool = builder.array_pools.pool_of_place(site)
          array = start && pool && builder.compiled_places.array_room(start, place)
          pool = nil if start && !(array.is_a?(PooledArray) && array.pool.equal?(pool))
          made = new(builder, name, site, pool, counted: true, start: array.is_a?(PooledArray) ? array.start : OrNil::NIL_SLOT)
          made.note_start(start, place)
          made
        end

        def self.pool_of(value)
          value = value.array if value.is_a?(OrNil)
          value.is_a?(PooledArray) ? value.pool : nil
        end

        # +pool+ is nil in a build that does not know the place yet.
        def initialize(builder, name, site, pool, counted:, start: OrNil::NIL_SLOT, or_nil: false)
          name = builder.compiled_places.name_beside_setup(name) unless counted
          super(builder, builder.var(builder.reserve_free_variable_name(name), start), :array, site: site, or_nil: or_nil || builder.or_nil?(site))
          @pool = pool
          note_set_each_pass unless counted
          pool&.note_root(@handle.name, lasts: counted)
          @kind_given = nil
          builder.array_pools.note_undecided(site) unless pool
        end

        # The place starts holding +start+, what setup left in it.
        def note_start(start, place)
          return become_or_nil!(place) if start.nil?

          ArrayPools.refuse_unkept_items!(@builder, start, place)
          @builder.array_pools.note_given(@site, start, place)
          note_kind(start)
        end

        def read
          pool = @pool or return stand_in
          array = PooledArray.new(pool, pool.one_row? ? 0 : @handle, source: @site)
          or_nil? ? OrNil.new(:array, @handle, array: array, source: @site) : array
        end

        def write(value, place)
          held = value.is_a?(OrNil) ? value.array : value
          become_or_nil!(place) if value.nil? || (value.is_a?(OrNil) && held)
          refuse_other_kind!(value, place) unless value.nil? || @builder.made_arrays.array?(held)
          ArrayPools.refuse_unkept_items!(@builder, held, place)

          @builder.array_pools.note_given(@site, value, place)
          note_kind(held)
          return undecide(held) unless @pool && (held.nil? || (held.is_a?(PooledArray) && held.pool.equal?(@pool)))

          # A place that may be nil still keeps whether it holds an Array, with one row too.
          store_row(value) unless @pool.one_row? && !or_nil?
          self
        end

        def become_or_nil!(_place)
          return if or_nil?

          @builder.note_or_nil(@site)
          @builder.array_pools.note_undecided(@site)
          @or_nil = true
        end

        def write_increase(_amount) = raise(IR::InvariantError, "an Array has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "an Array has no number to decrease")

        private

        # The build does not know all the place holds, so it is thrown away when it ends, and the game built again. The place is
        # written, as code walked after takes it to be.
        def undecide(held)
          @builder.array_pools.note_undecided(@site)
          @pool = nil
          @handle.write_value(held.nil? ? OrNil::NIL_SLOT : 0)
          self
        end

        def stand_in
          array = @builder.array_pools.stand_in(@kind_given, @site)
          or_nil? ? OrNil.new(:array, @handle, array: array, source: @site) : array
        end

        def note_kind(array)
          @kind_given ||= ArrayPools.kind_of(@builder, array) if array
        end

        # The number of the row +value+ has goes into the place. The new one is held first, since they may be one.
        def store_row(value)
          base = value.nil? ? OrNil::NIL_SLOT : (value.is_a?(OrNil) ? value.handle : value.start)
          @handle.write_value(base)
        end
      end
    end
  end
end
