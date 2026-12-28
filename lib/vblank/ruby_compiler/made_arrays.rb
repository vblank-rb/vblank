# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # One Array that per-frame code makes: `[]`, `[a, b]`, `Array.new(n)` or `[0] * n`, each time
    # the walk meets the line.
    #
    # +site+ is what the line is known by from one build of the game to the next (PerFrameVerbs#variable_site), which
    # the rounds of a loop written out share. +items+ are what it holds as it is made, the played
    # ones Taken (Order), or nil where only the game knows how many there are. +depth+ is how many
    # loops the game runs are open around the line (Walk#repeating_depth), and +node+ is the line's
    # own.
    MadeArray = Data.define(:site, :place, :written, :items, :depth, :node, :settings) do
      # How a message names it, between backticks: the local or field the line gives it to
      # (`trail = []`), or else the line's own words.
      def words = "#{given_to || written}` made at `#{place}"

      private def given_to = node.location.start_line_slice[/(@{0,2}\w+)\s*=\s*\z/, 1]
    end

    # The Arrays that per-frame code makes, in one build.
    #
    # ### One that is only read
    #
    # It is what its items are: a frozen Ruby Array where the build knows each, and a
    # Walk::PlayedArray where the game works one out. Nothing is set aside for it, and its answers
    # are known or worked out from its items.
    #
    # ### One that needs a room
    #
    # A line that changes it, through any name, or that asks it what its items do not say, needs the
    # items in memory. Such a line is found as the walk goes. The build goes on to find the others,
    # and the game is built again knowing the sites (Places::MadeArrayKey). From then on each time
    # the walk meets the line is an Array of a room of its own (MadeArrayRoom), emptied and filled
    # where the line runs, and every name for it is that room.
    #
    # That is Ruby's answer while the room never has to hold two Arrays at once, which is told where
    # a name is given one (Walk#note_array_kept): a local is gone when its scope ends, and a round
    # of a loop makes the Array again.
    #
    # Method: an Array nothing asks more of than its items stays its items, as malloc removal keeps
    # an object as its fields (RPython).
    class MadeArrays
      def initialize(builder, places)
        @builder = builder
        @places = places
        @records = {}.compare_by_identity
        @rooms = {}.compare_by_identity
        @all_rooms = []
        @constants = {}.compare_by_identity
        @rest_names = {}.compare_by_identity
      end

      # +array+ is what the method's rest parameter +name+ (`*names`) holds.
      def note_rest(array, name) = @rest_names[array] = name

      # The name of the rest parameter that +array+ holds, or nil.
      def rest_name_of(array) = @rest_names[array]

      # Is each Array made at +site+ in a room in this build?
      def in_room?(site) = @places.known?(Places::MadeArrayKey.new(site: site))

      # +array+ is what the walk holds for +record+ (MadeArray), which has no room in this build.
      def note(array, record) = @records[array] = record

      # The MadeArray that +array+, what the walk holds, is, or nil.
      def record_of(array) = @records[array]

      # The room of +array+, what the walk holds for one that this build has found to need it, or
      # nil.
      def room_of(array) = @rooms[array]

      # +array+, Ruby's own, is read from the constant +name+.
      def note_constant(array, name) = @constants[array] ||= name

      # How a refusal names +array+, Ruby's own, that no local of setup holds.
      def unreached_words(array)
        @constants.key?(array) ? "The Array of the constant `#{@constants.fetch(array)}`, that no local of setup holds" : "An Array that no local of setup holds"
      end

      # Is +value+ an Array as the walk holds one?
      def array?(value) = value.is_a?(ArrayRoom) || value.is_a?(Walk::PlayedArray) || value.instance_of?(Array)

      # The room of a new +record+. +kinds+ are the kinds of its items, each once (Kinds.of), nil
      # aside.
      def make_room(record, kinds)
        sized = record.items.nil? || @places.known?(Places::ArraySizeKey.new(path: record.site))
        room = MadeArrayRoom.new(@builder, record, kind: kinds.first || @places.array_kind_learnt(record.site), sized: sized)
        @all_rooms << room
        room
      end

      # The room of played text made by +record+ (TextRoom).
      def make_text_room(record)
        TextRoom.new(@builder, record).tap { |room| @all_rooms << room }
      end

      # ...and of +array+, held otherwise in this build.
      def note_room(array, room)
        note_site(room.record)
        @rooms[array] = room
      end

      # +array+ needs a room, which the next build knows from the start.
      def note_needed(array) = note_site(@records.fetch(array))

      private def note_site(record) = @places.note_found(Places::MadeArrayKey.new(site: record.site))

      # Each room made in this build.
      attr_reader :all_rooms

      # Forgets each room whose making was taken back (PerFrameVerbs#undo_to), and gives the
      # statements that set them aside.
      def remove_taken_back!
        gone, @all_rooms = @all_rooms.partition(&:taken_back?)
        gone.flat_map(&:made)
      end
    end

    # An Array that per-frame code makes and changes: what it is on the console. A list of a fixed
    # room, emptied and filled where the line that makes it runs (MadeArrays), and an ArrayRoom in
    # everything it is asked.
    #
    # ### The room
    #
    # The most items the build can see: those it is made with, and one for each item a line adds,
    # times the rounds of the loops around that line which the build knows (ArrayGrowth). An Array
    # that is added to in a loop whose rounds only the game knows has ArrayRoom::DEFAULT_ROOM, as
    # one of setup's has, and the build warns of it.
    class MadeArrayRoom < ArrayRoom
      attr_reader :record

      # Each line that adds an item after the Array is made, and the statement that empties it as it
      # is made.
      attr_reader :pushes, :made_by

      def initialize(builder, record, kind:, sized:) # rubocop:disable Lint/MissingSuper -- setup left nothing in it to start from
        @builder = builder
        @record = record
        @array = Array.new(record.items&.size || 0)
        @written = record.words
        @settings = record.settings
        @sized = sized
        @place = record.place
        @site = [:array_item, record.site].freeze
        @kind_proven = !kind.nil?
        @kind = kind || (:number if or_nil?)
        # Its items are of more kinds than one, and each keeps its own in the byte beside it.
        @kind_proven = true if mixed?
        @kind = :number if mixed?
        @list = @absent = @tag = nil
        @slot_lists = []
        @words = [*builder.words_at(@site)]
        @handles = []
        @words_consumed = false
        @words_being_read = 0
        @made = []
        @pushes = []
        @full_stops = []
        @made_by = nil
        @added_to = false
        @most_added = nil
        @taken_back = @changed = false
        declare if @kind
      end

      def known_by = @record.site

      # The statements that set it aside, or make it empty again.
      attr_reader :made

      # Does a line met so far change it?
      def changed? = @changed

      def note_changed! = @changed = true

      # Was the line that makes it taken back?
      def taken_back? = @taken_back

      # The most items it may hold: known once every line that adds to it is recorded
      # (#note_most_added).
      def capacity
        return @settings.capacity if @settings.capacity
        return @array.size unless @sized || @added_to
        return [@array.size + @most_added, 1].max if @most_added

        [DEFAULT_ROOM, @array.size].max
      end

      def guessed? = @added_to && @settings.capacity.nil? && @most_added.nil?

      # The line that makes it is in no finished program.
      def note_taken_back! = @taken_back = true

      # +most+ is the most items that lines add to it after it is made, or nil where the build cannot tell.
      def note_most_added(most)
        @added_to = true if most.nil? || most.positive?
        @most_added = most
        @made.each { |made| made.set_operand(:capacity, [capacity, 1].max) }
        @full_stops.each do |full|
          full.branch.set_operand(:cond, IR::Build.binop(:>=, IR::Build.list_len(@list.name), IR::Build.int(capacity)))
          full.stop.set_operand(:message, ArrayRoom.full_message(full.place, "`#{@written}`", capacity, written: @record.written, making: full.making))
        end
      end

      # The Array made again, holding +items+ (values of its kind or nil), worked out before it is
      # emptied.
      def replace(items)
        return if empty_for_good?

        items = items.map { |item| apart_from_items(item) }
        if @sized
          clear
          note_made_again
          @made_by = @builder.statement_mark.last
          push_all(items)
        else
          items.each_with_index { |item, at| write(at, item) }
          @made_by = @builder.statement_mark.last
        end
      end

      # The Array made again, holding nothing.
      def empty
        return if empty_for_good?

        clear
        note_made_again
        @made_by = @builder.statement_mark.last
      end

      # Tells the build the Array is emptied where its line runs, so it can warn that what the game
      # adds is lost (IR::Guardrails::Checks::ListInLoop).
      def note_made_again = @builder.note_array_made_each_pass(@list.name)

      # +making+ where the line that makes the Array adds it.
      def push(value, place = nil, making: false)
        declare if @list.nil?
        @full_stops << full_stop(place, making)
        push_item(value)
        @pushes << @builder.statement_mark.last
      end

      # The stops where the Array is full, each with the test it is under, that no line reaches: the
      # build counted what is added.
      def unneeded_full_stops = guessed? || @settings.capacity ? [] : @full_stops.map(&:branch)

      # The stop where the Array is full: the branch it is in, and itself.
      FullStop = Data.define(:branch, :stop, :place, :making)

      # +item+, kept in a variable where it is worked out from the items the Array held before.
      def apart_from_items(item)
        case item
        when Kinds::Mixed then item.moved(apart_from_items(item.handle), apart_from_items(item.tag))
        when Kinds::OrNil then Kinds::OrNil.new(item.kind, apart_from_items(item.handle), absent: apart_from_items(item.absent))
        when DSL::Value then item.node.walk.any? { |part| reads_items?(part) } ? stepped(item) : item
        else item
        end
      end

      # Does +node+ read the Array's items, or how many there are?
      def reads_items?(node) = %i[list_get list_len].include?(node.kind) && list_names.include?(node.name)

      private

      # A stop where the Array is full, whose test and words are known once its room is
      # (#note_most_added).
      def full_stop(place, making)
        branch = DSL::Condition.new(@builder, IR::Build.int(0)).open_branch
        @builder.record_stop("", checked: true)
        stop = @builder.statement_mark.last
        @builder.close_branch
        FullStop.new(branch: branch, stop: stop, place: place, making: making)
      end

      # More than this many equal items are added by a loop.
      MOST_WRITTEN_OUT = 8

      def push_all(items)
        return items.each { |item| push_item(item) } if items.size <= MOST_WRITTEN_OUT || !items.uniq.one? || Kinds.played?(items.first)

        @builder.repeat(items.size) { push_item(items.first) }
      end

      def declare
        refuse_start_past_capacity!
        refuse_narrow_fractions!
        name = @builder.compiled_array_name(:"array_on_line_#{@place.to_s[/\d+\z/]}", @array, @place, words: @written)
        @builder.record_at_boot do
          @list = @builder.declare_list(name, capacity: [capacity, 1].max, width: @settings.width, fast: @settings.fast,
                                              holds: @kind == :fraction ? 0.0 : nil, full_of: @sized ? nil : 0)
          @made << @builder.statement_mark.last
        end
        note_width_choice
        declare_absent if or_nil?
        declare_tag if mixed?
        declare_slots
      end

      def declare_absent = @absent = declare_beside(:is_nil, width: :byte)
      def declare_tag = @tag = declare_beside(:kind, width: :byte)

      # The lists that hold the numbers of words with numbers in them, as ArrayRoom#declare_slots.
      def declare_slots
        return unless words? || mixed_words?

        (@slot_lists.size...slot_count).each { |at| @slot_lists << declare_beside(:"slot#{at}", width: :word) }
      end

      # A list with a number for each item, named for what the number is.
      def declare_beside(holds, width:)
        list = nil
        @builder.record_at_boot do
          list = @builder.declare_list(:"#{@list.name}_#{holds}", capacity: [capacity, 1].max, width: width, fast: @settings.fast, full_of: @sized ? nil : 0)
          @made << @builder.statement_mark.last
        end
        note_beside_items(list.name)
        list
      end
    end

    # How many items the lines of a finished program add to an Array made in it.
    class ArrayGrowth
      # The kinds of statement that hold others and run them once at most each time they run.
      ONCE_AT_MOST = %i[if every after].freeze

      # A statement, and those it is in, the outermost first.
      Found = Data.define(:statement, :around)

      def initialize(builder, program)
        @builder = builder
        @program = program
      end

      # How many lines that add to an Array, or fill one, this build walked.
      attr_reader :lines_that_add

      # Notes the room of each of +rooms+ (MadeArrayRoom), and the sizes of each of +pools+
      # (ArrayPool).
      def note_growth(rooms, pools)
        return if rooms.empty? && pools.empty?

        @lines_that_add = rooms.sum { |room| room.pushes.size } + pools.sum { |pool| pool.pushes.size + pool.fills.size }
        @found = {}.compare_by_identity
        index_statements(@program, [])
        rooms.each do |room|
          room.note_taken_back! unless room.made_by.nil? || @found.key?(room.made_by)
          room.note_most_added(most_added(room))
          room.unneeded_full_stops.each { |branch| remove(branch) }
        end
        RowLiveness.new(@found, @builder.shortcuts).complete_searches(pools)
        pools.each { |pool| pool.note_sizes(self) }
      end

      # The most items lines add to one Array of +pool+ (ArrayPool), none of which lasts past the
      # pass, or nil.
      def most_added_to_pool(pool)
        # One that outlives a round may be added to on each, and made on one of them.
        return most_made_per_pass(pool.pushes) if pool.taking?

        made = pool.makings.filter_map { |statement| @found[statement] }
        counts = pool.pushes.filter_map { |push| @found[push] }.map do |around|
          each = made.map { |making| times(making, around) }
          each.any?(&:nil?) ? nil : each.max || 0
        end
        counts.any?(&:nil?) ? nil : counts.sum
      end

      # The most items the line that makes an Array of +pool+ fills it with, where only the game
      # knows how many, or nil.
      def most_filled(pool)
        made = pool.makings.filter_map { |statement| @found[statement] }
        counts = pool.fills.filter_map { |fill| @found[fill] }.map { |around| made.filter_map { |making| times(making, around) }.min }
        counts.any?(&:nil?) ? nil : counts.max || 0
      end

      # The most times +statements+ run in a pass, all together, or nil where the build cannot tell.
      def most_made_per_pass(statements)
        counts = statements.filter_map { |statement| @found[statement] }.map { |around| runs_per_pass(around) }
        counts.any?(&:nil?) ? nil : counts.sum
      end

      private

      # Keeps what each statement under +node+ is inside, by statement (@found).
      def index_statements(node, around)
        @found[node] = around
        inside = [*around, node]
        node.statement_bodies.each { |child| index_statements(child, inside) }
      end

      # The most times a statement in +around+ runs in a pass, or nil. +seen+ are the routines asked
      # of already.
      def runs_per_pass(around, seen = [])
        around.drop(1).reduce(1) do |so_far, statement|
          rounds =
            case statement.kind
            when :loop then 1
            when :func then runs_of_routine(statement.name, seen)
            else rounds_of(statement)
            end
          return nil if rounds.nil?

          so_far * rounds
        end
      end

      def runs_of_routine(name, seen)
        return nil if seen.include?(name)

        calls = @found.keys.select { |statement| statement.callees.include?(name) }
        counts = calls.map { |call| runs_per_pass(@found.fetch(call), [*seen, name]) }
        counts.empty? || counts.any?(&:nil?) ? nil : counts.sum
      end

      # The most items lines add to the Array of +room+ after it is made each time, or nil where the
      # build cannot tell. One that was taken back (PerFrameVerbs#undo_to) is in no program.
      def most_added(room)
        made = @found[room.made_by]
        counts = room.pushes.filter_map { |push| @found[push] }.map { |around| made ? times(made, around) : nil }
        counts.any?(&:nil?) ? nil : counts.sum
      end

      # How many times at most a statement in +around+ runs each time one in +made+ does, or nil.
      def times(made, around)
        shared = around.zip(made).take_while { |one, other| one.equal?(other) }.size
        around.drop(shared).reduce(1) do |so_far, statement|
          rounds = rounds_of(statement) or return nil
          so_far * rounds
        end
      end

      def rounds_of(statement)
        return 1 if ONCE_AT_MOST.include?(statement.kind)
        return nil unless statement.kind == :repeat

        most = @builder.most_rounds(statement.count) || most_held(statement.count)
        most if most && most < Loops::MOST_PASSES
      end

      # The most that +count+, a variable, ever holds, where each line that sets it says so, or nil.
      #
      # A copy of another variable is held as much as that one, which +asked+ (the names of
      # variables already asked of) keeps from going round for ever.
      def most_held(count, asked = [])
        return nil unless count.kind == :var_ref && !asked.include?(count.name)

        values = values_set.fetch(count.name, nil) or return nil
        most = values.map { |value| value && (@builder.most_rounds(value) || (value.kind == :var_ref && most_held(value, [*asked, count.name]))) || nil }
        most.any? { |each| each.nil? || each.negative? } ? nil : most.max
      end

      # What each variable is set to by each statement that names it as no number it reads: nil for
      # one that is no plain set.
      def values_set
        @values_set ||= [*@found.keys, *@builder.boot_statements].each_with_object(Hash.new { |hash, name| hash[name] = [] }) do |statement, found|
          statement.named_operands.flat_map { |_field, held| Array(held).flatten.grep(Symbol) }.each do |name|
            found[name] << (statement.kind == :set && statement.var == name ? statement.value : nil)
          end
        end
      end

      def remove(statement)
        body = @found[statement]&.last or return
        [body.children, (body.else.children if body.branching? && body.else)].compact.each { |lines| lines.delete_if { |each| each.equal?(statement) } }
      end
    end

    module Kinds
      # A local of the pass, or a test's answer, that is a name for one Array, whatever path set it.
      # Given another, or nil, it is a place that holds several from the next build on (ArrayPools).
      class HeldArray < Variable
        def initialize(builder, array, site)
          super(builder, nil, :array, site: site)
          @array = array
          @several = nil
        end

        def read = @several ? @several.read : @array

        def or_nil? = @several ? @several.or_nil? : false

        def become_or_nil!(place)
          ArrayPools.refuse_unkept_items!(@builder, @array, place)
          hold_several(place)
          @several.become_or_nil!(place)
        end

        def write(value, place)
          return self if @several.nil? && value.equal?(@array)

          held = value.is_a?(OrNil) ? value.array : value
          refuse_other_kind!(value, place) unless value.nil? || @builder.made_arrays.array?(held)
          ArrayPools.refuse_unkept_items!(@builder, @array, place)
          hold_several(place)
          @several.write(value, place)
          self
        end

        def write_increase(_amount) = raise(IR::InvariantError, "an Array has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "an Array has no number to decrease")

        private

        # The place is read as one that holds any Array. This build is thrown away when it ends, and
        # the game built again.
        def hold_several(place)
          @several ||= ArrayReference.new(@builder, :array, @site, nil, counted: false).tap { |several| several.write(@array, place) }
        end
      end
    end
  end
end
