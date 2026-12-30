# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # An Array of numbers that setup made and per-frame code changes: what it is on the console. Ruby
    # grows an Array on the heap. A console has no heap, so the Array is a list of a fixed room, set
    # aside before the game starts and holding what setup left in it.
    #
    # Every name for the Array is this one object to the walk, as it is one Array to Ruby, so a change
    # through one name shows through all.
    #
    # ### The size
    #
    # An Array per-frame code only gives new items to keeps the size setup gave it, which the build
    # knows: its size is a number in the code, and an item at a known place is read with no check. An
    # Array that per-frame code adds to or takes from (#known_size) keeps its size beside its items.
    #
    # ### The room
    #
    # The most items it may hold: the `capacity:` its `Array.new` was given; what setup left in it,
    # where nothing adds to it; otherwise DEFAULT_ROOM, which the build warns of. An item more than the
    # room stops the game.
    #
    # ### The kind of its items
    #
    # All whole numbers or all fractions, by what setup left in it. An empty Array takes the kind of the
    # first item the game gives it. Until a build has met that line the Array holds nothing that any
    # line can read, so it is walked as the empty Array it is (#empty_for_good?), and the build that
    # learns the kind is run again knowing it (Places::ArrayKindKey). An Array nothing is ever added to
    # stays empty, which is Ruby's answer too.
    #
    # ### Flags and Symbols
    #
    # An Array of true and false, or of Symbols, keeps a byte an item, as a flag or a state place of its own does:
    # 0 or 1, or the number the game gave the name. A read gives the test or the Symbol back, and `==` against one
    # asks the number. Items of two kinds, or nil beside them, are refused: a byte cannot say which kind it is.
    #
    # ### Flags that are then numbers
    #
    # An Array whose items are true or false at one time and a whole number at another (#mixed?)
    # keeps a byte beside each item that says which it holds now (Kinds::Mixed), as a place does
    # (Kinds::Variable#become_mixed!). A read gives a Mixed. Only the read and the write of one
    # item, and the size, are built: any other verb on it is refused, since each would have to ask
    # the byte of every item it looks at.
    #
    # ### Items that may be nil
    #
    # An Array that setup left a nil in, or that the game gives one, holds nil beside numbers of its kind
    # (#or_nil?): a list of bytes beside its items says which are nil, and every step that moves an item
    # moves its byte with it. One that holds nothing but nil takes the kind of the first number it is
    # given, as an empty one does.
    #
    # Method: static allocation in place of a heap, a fixed room for each Array
    # (docs/research/ruby-compiler-prior-art.md, 9).
    class ArrayRoom
      # The room of an Array that the game adds to and gives no `capacity:`. The design's number, with
      # no source yet: what the games keep has not been measured.
      DEFAULT_ROOM = 16

      # The kinds of item an Array can hold, and how a refusal names each.
      KINDS = { number: "whole numbers", fraction: "fractions", flag: "true or false", state: "Symbols",
                words: "Strings", handle: "sprites or backgrounds" }.freeze

      # The kinds kept as a number the build gives the item, a byte each: 0 or 1 for a flag, and the number the game
      # gave the Symbol's name (PerFrameVerbs#state_number) for a state.
      NAMED_KINDS = %i[flag state words].freeze

      # Those, and the handles (sprites, backgrounds) setup made, each kept as the number of its
      # part (Choices#number_of), which a half-word holds.
      NUMBERED_KINDS = [*NAMED_KINDS, :handle].freeze

      # Ruby's own Array, as setup left it.
      attr_reader :array

      # The parts and scenes whose Array this is (SetupParts).
      attr_reader :part_owners

      # How a message names the Array: by the place that holds it, as the game writes it (`trail`,
      # `@xs`, `rows[0]`).
      attr_reader :written

      # The kind of every item, :number, :fraction, :flag or :state, or nil where the Array is empty and nothing met
      # so far adds to it.
      attr_reader :kind

      # The line that first needed the Array on the console.
      attr_reader :place

      # +array+ is Ruby's own, as setup left it; +label+ its name on the console and
      # +written+ its name in a message; +settings+ what its `Array.new` was given (ArraySettings::Given); +learnt+ the kind of item the game was found to
      # give it, or nil; +sized+ whether per-frame code changes its size. +place+ is the line that first
      # needed it. +part_owners+ are the parts and scenes its lists belong to (SetupParts).
      def initialize(builder, array, label:, written:, settings:, learnt:, sized:, place:, site:, part_owners: [])
        @builder = builder
        @part_owners = part_owners
        @words = [*builder.words_at(site), *array.grep(String), *(array.any?(String) || learnt == :words ? array.select(&:nil?) : [])].uniq
        @handles = array.select { |item| Kinds.read_only_handle?(item) }
        @words_consumed = false
        @words_being_read = 0
        @slot_lists = []
        @array = array
        @label = label
        @written = written
        @settings = settings
        @sized = sized
        @place = place
        @added_to = false
        @site = site
        @array.any?(&:nil?) && !@array.any?(String) && builder.note_or_nil(site)
        # Until it is given a number, an Array of nothing but nil holds numbers of which every one is nil.
        @kind_proven = !(kind_of_items || learnt).nil?
        @kind = kind_of_items || learnt || (:number if or_nil? || mixed_nil?)
        @kind = :number if mixed? && ([nil, :flag, :number].include?(@kind) || (mixed_words? && @kind == :words) || (mixed_symbol? && @kind == :state) || (mixed_fraction? && @kind == :fraction))
        @kind = :fraction if @kind == :number && items_fractions? && !mixed?
        @kind_proven = true if mixed?
        @list = @absent = @tag = nil
        # Each statement that makes the list, or makes it empty again: its room grows with what is added.
        @made = []
        declare if @kind
      end

      # The kind of number +item+, one setup left in an Array, is, or nil for anything else.
      def self.kind_of_item(item)
        case item
        when Integer then :number
        when Float then :fraction
        when true, false then :flag
        when Symbol then :state
        when String then :words
        when ->(each) { Kinds.read_only_handle?(each) } then :handle
        else :number if fixed_table_entry?(item)
        end
      end

# Is +item+ an entry of a table at an index written out? A table is stored in the cartridge and never
# changes, so setup reading one into an Array leaves a number the list can start with, whatever the game does
# to the table's reader later. (A number the game works out from something that changes is not, since the list
# would start with its value at power-on, not the one setup read.)
      def self.fixed_table_entry?(item)
        return false unless item.is_a?(DSL::Value) && !item.handle? && item.fraction_bits.nil?

        node = item.node
        node.kind == :table_get && node.index.kind == :int
      end

      # What an Array that per-frame code makes is known by from one build of the game to the next, and nil for one of setup's.
      def known_by = nil

      # May an item be nil, beside items of one kind? Items that are nil beside true or false and a
      # whole number keep nil as a value of their byte instead (#mixed_nil?).
      # An Array of Strings holds nil as one more String of the game's table.
      def or_nil? = @builder.or_nil?(@site) && !mixed_nil? && !words?

      # Are the items true or false at one time and a whole number at another, as far as this build
      # has seen? So are those that may be nil too.
      # So are those that may hold a String beside them.
      def mixed? = @builder.mixed?(@site) || mixed_nil? || mixed_words? || mixed_symbol? || mixed_fraction?

      # May an item be a fraction beside whole numbers or true or false, each kept as given
      # (Kinds::Mixed with fraction)? Items that hold whole numbers and were given a fraction hold
      # fractions only (#items_fractions?), until a line asks what kind a number is.
      def mixed_fraction? = @builder.mixed_fraction?(@site)

      # Do the items hold fractions that whole numbers were given too, as far as this build has
      # seen?
      def items_fractions? = @builder.items_fractions?(@site)

      # Is an item of +kind+ a whole number given to an Array of fractions, or a fraction given to
      # one of whole numbers?
      def whole_beside_fractions?(kind)
        return false if mixed? || !@kind_proven

        (@kind == :number && kind == :fraction) || (@kind == :fraction && kind == :number)
      end

      # A build's record (Messages::BuildStats) names the line at +given_at+, which gives the Array
      # a number of +kind+, where setup left it numbers of the other kind only. Every reading
      # reports it: that of an unchanged game knows both kinds from its start, and learns nothing
      # there.
      def report_both_kinds(kind, given_at)
        return unless (stats = Messages::BuildStats.current)

        started, given = kind == :number ? [Float, Integer] : [Integer, Float]
        return unless %i[number fraction].include?(kind) && @array.any?(started) && !@array.any?(given)

        key = Places::ItemFractionKey.new(site: @site)
        stats.note_number_given(key, given_at)
        stats.note_keeps_both(key) if mixed_fraction?
      end

      # The Array is given a fraction beside whole numbers, or a whole number beside fractions, by
      # the line at +given_at+: from the next build its items are fractions. This build, which is
      # thrown away, goes on.
      def note_items_fractions!(given_at)
        Messages::BuildStats.current&.note_number_given(Places::ItemFractionKey.new(site: @site), given_at)
        @builder.note_items_fractions(@site)
      end

      # The Array is given a place that may hold a fraction beside a whole number: from the next
      # build each item keeps the kind it was given, in a byte beside it.
      def become_mixed_fraction!(given_at)
        if (stats = Messages::BuildStats.current)
          key = Places::ItemFractionKey.new(site: @site)
          stats.note_number_given(key, given_at, copied: true)
          stats.note_keeps_both(key)
        end
        become_mixed_nil! if or_nil?
        @builder.note_mixed_fraction(@site) unless mixed_fraction?
        @kind = :number
        @kind_proven = true
        declare if @list.nil?
        declare_tag if @tag.nil?
      end

      # The places a read of an item is marked as read from (Places#mark_promoted).
      private def item_sources
        own = items_fractions? && !mixed_fraction? && @kind == :fraction ? [Places::ItemFractionKey.new(site: @site)] : []
        own | @builder.fed_sources(@site)
      end

      # May an item be true or false beside a whole number (Kinds::Mixed)?
      def mixed_flags? = @builder.mixed?(@site)

      # May an item be a Symbol beside true or false or a whole number (Kinds::Mixed with symbol)?
      def mixed_symbol? = @builder.mixed_symbol?(@site)

      # May an item be nil beside true or false and a whole number (Kinds::Mixed with nilable)?
      def mixed_nil? = @builder.mixed_nil?(@site)

      # May an item be a String beside true or false or a whole number (Kinds::Mixed with words)?
      def mixed_words? = @builder.mixed_words?(@site)

      # Has the Array its list of the byte beside each item in this build? A line met since the list
      # of items was made may be what shows that it needs one.
      def lists_kinds? = !@tag.nil?

      # Can an item of the Array be given +value+, true or false or a whole number or either (Kinds::Mixed),
      # beside what it holds, so that it holds both? An Array of Strings can be given those, and one
      # of those can be given a String or a place that may hold one.
      def mixes_with?(value)
        return Kinds::Variable.mixable?(value) || symbol_given?(value) if @kind == :words
        return Kinds::Variable.mixable?(value) || words_given?(value) if @kind == :state

        %i[flag number].include?(@kind) && (Kinds::Variable.mixable?(value) || words_given?(value) || symbol_given?(value))
      end

      # +value+ as the Array takes it: one that may be nil, given beside another kind, is one of the
      # kinds the byte beside each item tells apart (Kinds::Mixed). Where +kinds_only+, it says
      # which kinds those are, and records nothing.
      def beside_other_kinds(value, kinds_only: false)
        kind = Kinds::Mixed.kind_beside_nil(value) or return value
        return value unless mixed? || (@kind_proven && kind != @kind && %i[flag number words state].include?(@kind))

        kinds_only ? Kinds::Mixed.kinds_of_or_nil(@builder, value) : Kinds::Mixed.of_or_nil(@builder, value)
      end

      # Is +value+ a String, a picked one, or a place that may hold one?
      def words_given?(value) = Kinds::WordsVariable.given?(value) || (value.is_a?(Kinds::Mixed) && value.words?)

      # Is +value+ a Symbol, or a place that may hold one?
      def symbol_given?(value) = value.is_a?(Symbol) || value.is_a?(Kinds::State) || (value.is_a?(Kinds::Mixed) && value.symbol?)

      # The Array is given the other of true or false and a whole number, or a String beside them
      # (where +value+ is one): from here on it keeps a byte beside each item. Where the build did
      # not know it, the game is built again from the start knowing it, and this build, which is
      # thrown away, goes on.
      def become_mixed!(value = nil)
        words = words_given?(value) || @kind == :words
        symbol = symbol_given?(value) || @kind == :state
        holds_nil = or_nil?
        become_mixed_nil! if holds_nil
        return become_mixed_named!(words: words, symbol: symbol) if words || symbol
        return if holds_nil

        @builder.note_mixed(@site) unless mixed?
        @kind = :number
        @kind_proven = true
        declare if @list.nil?
        declare_tag if @tag.nil?
      end

      # The Array may hold Strings, or Symbols, beside true or false and whole numbers: the number
      # of an item is the String's number in the game's table where the byte beside it is WORDS,
      # and the Symbol's number where it is SYMBOL.
      def become_mixed_named!(words:, symbol:)
        @builder.note_mixed_words(@site) if words && !mixed_words?
        @builder.note_mixed_symbol(@site) if symbol && !mixed_symbol?
        @kind = :number
        @kind_proven = true
        declare if @list.nil?
        declare_tag if @tag.nil?
      end

      # The Array may hold nil beside true or false and whole numbers: nil is a third value of the
      # byte beside each item, with 0 in the number. The game is built again from the start knowing
      # it where the build did not, and this build, which is thrown away, goes on.
      def become_mixed_nil!
        @builder.note_mixed(@site) unless @builder.mixed?(@site)
        @builder.note_mixed_nil(@site) unless mixed_nil?
        @kind = :number
        declare if @list.nil?
        declare_tag if @tag.nil?
      end

      # Does the Array hold nothing on every pass, as far as this build has seen?
      def empty_for_good? = @kind.nil?

      # Is the size one the build knows, and how many items it is?
      def known_size = @sized && !empty_for_good? ? nil : @array.size

      # What the game stops with where an item is added to a full Array, named by +words+, at +place+. +written+ is the line that makes
      # it, where +making+: it makes more than its room.
      def self.full_message(place, words, capacity, written: nil, making: false)
        return "#{"#{place}: " if place}`#{written}` makes more items than its room, which is #{capacity}. To fix this, keep the count to #{capacity}, or give " \
               "the Array more room: `Array.new(count, item, capacity: #{capacity * 2})`." if making

        "#{"#{place}: " if place}The Array #{words} is full. It has room for #{capacity} items, and this line adds one more. " \
          "To fix this, test its size before this line, or give it more room where it is made: `Array.new(capacity: #{capacity * 2})`."
      end

      # How many items the Array holds now.
      def size = known_size || @list.length

      # The most items the Array may hold.
      def capacity
        return @settings.capacity if @settings.capacity
        return @array.size unless @added_to

        [DEFAULT_ROOM, @array.size].max
      end

      # The PoolMultiple this Array's room was worked out as, or nil where it comes from no pool.
      def pool_multiple = @settings.multiple_of

      # +declaration+, the node that makes a list beside the Array, is given the Array's capacity again each time an add
      # makes it larger: a line met after it may add the item that the list must have room for.
      def keep_sized_with(declaration) = @made << declaration

      # Was the room guessed: added to, with no `capacity:` given?
      def guessed? = @added_to && @settings.capacity.nil?

      # The bytes of memory its items take.
      def memory_bytes = capacity * (IR::KeptWidths::BYTES.fetch(item_width, 4) + (@absent ? 1 : 0) + (@tag ? 1 : 0) + (4 * @slot_lists.size))

      # The lists a save record keeps for the Array, made now where nothing has made it yet: its
      # items, then the lists beside them (which items are nil, which kind each holds). A list
      # holds its own size, so a load puts back the capacity's slots and the size together. Nil
      # where no item gave the Array a kind yet.
      def kept_lists
        return nil if @kind.nil?

        declare if @list.nil?
        [@list, @absent, @tag, *@slot_lists].compact
      end

      # The list of its items, for a verb that takes a list (`draw_text` of character codes), made
      # now where nothing has made it yet, or nil where the items are not all numbers.
      def list_for_verb
        return nil if or_nil? || mixed? || @kind != :number

        declare if @list.nil?
        @list
      end

      # The names of its lists on the console, none for one that holds nothing on every pass.
      def list_names = [@list, @absent, @tag, *@slot_lists].compact.map(&:name)

      # The names of the lists that say which items are nil: the flags and the kinds beside the
      # items, or the items themselves where nil is one of their numbers.
      def nil_list_names
        beside = [@absent, @tag].compact
        (beside.empty? && or_nil? ? [@list].compact : beside).map(&:name)
      end

      # The Array's size changes as the game plays. The build that finds it is run again knowing it
      # (Places::ArraySizeKey), so what it recorded with the size known is never played.
      def note_sized! = @sized = true

      # The item at +at+, a place in the Array now: a known one, or one the game works out.
      def read(at) = read_unmarked(at).tap { |item| @builder.mark_promoted(item, item_sources) }

      private def read_unmarked(at)
        # A line met since the list was made may show that its items keep a byte each: the list has
        # none until the next build, which that line makes happen.
        return read_mixed(at) if mixed? && @tag

        return item_of(read_number(at).tap { |item| @builder.nil_answers.note_array_read(item, @array) }, at) unless or_nil?

        return read_handle_choice_or_nil(read_number(at), @absent[at]) if handles?

        absent = @absent[at].tap(&:discard!)

        Kinds::OrNil.new(@kind, read_number(at).tap(&:discard!), absent: absent)
      end

      # The number of the item at +at+, whatever says it is nil.
      def read_number(at)
        refuse!("An Array of true or false, then whole numbers, read as plain numbers,") if mixed? && @tag

        item_number_at(at)
      end

      # Does a read past either end give nil as a number of its own, as a table's does (ArrayTable#nil_in_item?)? Ruby's
      # test of a flag or a Symbol takes nil as any other, so no such read stops the game. No item holds nil itself.
      def nil_in_item? = NAMED_KINDS.include?(kind)

      # The Symbols an item may be: none are named, since a write may give any (StateNames#note_any).
      def names = nil

      # What stands for nil in the number of an item, where the kind keeps it there.
      def nil_number
        return Kinds::OrNil::NIL_FLAG if kind == :flag

        kind == :words ? @builder.words_number(nil, place) : @builder.nil_state_number
      end

# Does the Array hold Strings, each kept as the number of the String in the game's table?
      def words? = @kind == :words

      # Does the Array hold sprites or backgrounds setup made, each kept as the number of its part?
      def handles? = @kind == :handle

      # The item +item+, the number of one of the handles the Array holds, read as one of several.
      def read_handle_choice(item)
        members = @handles.map { |handle| @builder.choices.part(handle) }.uniq(&:first).sort_by(&:first)
        Kinds::Choice.new(stepped(item), members)
      end

      # The item numbered +number+: one of the handles the Array holds, or nil where +absent+ is 1.
      # Nil is below nought, as it is for any place that holds one of several handles (Kinds::OrNil),
      # so the number is kept in a variable of its own, set to that where +absent+ says nil.
      def read_handle_choice_or_nil(number, absent)
        choice = read_handle_choice(number)
        kept = @builder.hidden_variable(:taken)
        kept.write_value(Kinds::OrNil::NIL_SLOT)
        (absent == 0).open_branch
        kept.write_value(choice.handle)
        @builder.close_branch
        Kinds::OrNil.new(:choice, kept, choice: Kinds::Choice.new(kept, choice.members))
      end

      # A handle the Array did not hold when setup left it has no number here: the Array's
      # members are known as the game is built, and a later one would make the reads built so
      # far wrong.
      def refuse_unheld_handle!(value)
        given = value.is_a?(Kinds::Choice) ? value.members.map(&:object) : [value]
        return if given.all? { |each| @handles.any? { |held| held.equal?(each) } }

        refuse!("An Array of sprites or backgrounds that the game gives one it did not hold when setup left it,")
      end

      # The item +item+, the number of a String, read: one of the Strings the Array may hold, and
      # nil where +with_nil+, a place past the end.
      def words_read(item, with_nil: false, slots: [])
        strings = with_nil ? [*@words, nil].uniq : @words
        Kinds::Words.new(handle: stepped(item), strings: strings.dup.freeze, source: self, slots: slots.freeze)
      end

      # How many numbers an item of words with numbers in them keeps beside its String's number.
      def slot_count = Kinds::Template.slots_needed(@words)

      # Variables that hold the numbers of one item, for an answer that is worked out where the item
      # may not be (a read past the end gives nil), each 0 until set.
      def slot_holders
        Array.new(slot_count) { |slot| @builder.making_variables_for(slot) { @builder.hidden_variable(:copy) }.tap { |kept| kept.write_value(0) } }
      end

      # The numbers of the item at +at+, those of its Template if it holds one.
      def slots_at(at) = @slot_lists.map { |list| list[at].tap(&:discard!) }.freeze

      # A read of an item has been worked out into a call or a test (Kinds::Words#consume!).
      def note_consumed
        @words_consumed = true
      end

      # Runs the block, which works out a call from a read of an item: a String given in it is made
      # from the Array's own.
      def while_read
        @words_being_read += 1
        yield
      ensure
        @words_being_read -= 1
      end

      # A test of whether the item at +at+ is nil.
      def nil_at(at) = absent_at(at) != 0

      # What says whether the item at +at+ is nil: 1 where it is.
      def absent_at(at) = @absent[at]

      # Is the kind of its items known, from setup or from a number the game gave it?
      def kind_proven? = @kind_proven

      # Is every item of +kind+, or nil, as far as this build has seen?
      def holds?(kind)
        return %i[flag number].include?(kind) || (mixed_words? && kind == :words) || (mixed_symbol? && kind == :state) || (mixed_fraction? && kind == :fraction) if mixed?

        @kind.nil? || !@kind_proven ? KINDS.key?(kind) : kind == @kind
      end

      # +value+, which is no nil, is given to the Array: where it held nothing but nil, its kind is what
      # it holds. Gives whether the build took it as another kind until here.
      def learn_kind(kind)
        taken_as_other = !@kind.nil? && @kind != kind
        @kind_proven = true
        @kind = kind
        taken_as_other
      end

      # The Array is given nil, or what may be.
      def note_or_nil!
        return become_mixed_nil! if mixed?
        return note_words_given(nil) if words?

        refuse!("An Array of #{KINDS.fetch(@kind)} that is given nil, and that the game changes,") if NAMED_KINDS.include?(@kind) && !words?
        @builder.note_or_nil(@site)
        @kind ||= :number
        declare if @list.nil?
        declare_absent if @absent.nil?
      end

      # +value+, of the Array's kind or nil, put in the item at +at+. What says it is nil goes first, since the
      # place may be worked out from the items.
      def write(at, value)
        @builder.note_feeds(@site, value) if @builder.marked_any?
        return if made_at_other_scale?

        value = as_fraction(beside_other_kinds(value))
        @absent[at] = absent_number(value) if @absent
        @tag[at] = tag_of(value) if @tag
        @list[at] = words_nil_number(value) || (value.nil? && @tag ? 0 : number_of(value)) unless value.nil? && !@tag && !words?
        slot_numbers(value).each_with_index { |number, index| @slot_lists[index][at] = number if @slot_lists[index] }
      end

      # The numbers of a Template that +value+ carries: the pieces of words made of known ones, or
      # the numbers a read of another place kept beside its String's number. None for other values.
      def slot_numbers(value)
        return Kinds::Template.of_text(value, place).last if Kinds::WordsVariable.template_text?(value)
        return value.slots if value.is_a?(Kinds::Words) || (value.is_a?(Kinds::Mixed) && value.words?)

        []
      end

      # Was the list made for whole numbers where the Array is found to hold fractions, or for
      # fractions where it is found to hold other kinds too? The next build makes it knowing that,
      # and this one, which is thrown away, writes no item and reads each at the scale it will have.
      private def made_at_other_scale? = !@list.nil? && @list.fraction_bits.nil? != kept_fraction_bits.nil?

      # The scale the items' numbers are kept at: a fraction's where every item is one, and none
      # where each keeps its kind beside it.
      private def kept_fraction_bits = (DSL::Fraction::DEFAULT_BITS if @kind == :fraction && !mixed?)

      # The number of nil in the String table, where +value+ is nil in an Array of Strings.
      private def words_nil_number(value) = (nil_number if value.nil? && words?)

      # +value+ added at the end, of the kind the Array holds, or is found to hold here, or nil.
      def push(value, _place = nil)
        declare if @list.nil?
        @added_to = true
        @made.each { |made| made.set_operand(:capacity, capacity) }
        push_item(value)
      end

      # +value+ and what is kept beside it added at the end of each list, all worked out first,
      # since +value+ may be worked out from the items.
      private def push_item(value)
        @builder.note_feeds(@site, value) if @builder.marked_any?
        return if made_at_other_scale?

        value = as_fraction(beside_other_kinds(value))
        absent = @absent && stepped(absent_number(value))
        tag = @tag && stepped(tag_of(value))
        number = words_nil_number(value) || (value.nil? ? 0 : number_of(value))
        slots = slot_numbers(value)
        kept_slots = @slot_lists.each_index.map { |index| stepped(slots[index] || 0) }
        @list.push(number)
        @absent&.push(absent)
        @tag&.push(tag)
        @slot_lists.each_with_index { |list, index| list.push(kept_slots[index]) }
      end

      # The item at +from+ (:front or :back) dropped; the Array holds one.
      def remove_end!(from) = [@list, @absent, @tag, *@slot_lists].compact.each { |list| from == :front ? list.shift : list.pop }

      # Every item dropped.
      def clear
        clear_list(@list, item_width)
        clear_list(@absent, :byte) if @absent
        clear_list(@tag, :byte) if @tag
        @slot_lists.each { |list| clear_list(list, :word) }
      end

      # The nils taken out, the items after each moved up.
      def compact!
        kept = @builder.hidden_variable(:copy)
        kept.write_value(0)
        @builder.repeat(size) do |at|
          (!nil_at(at)).open_branch
          @list[kept] = @list[at]
          @absent[kept] = 0
          kept.write_increase(1)
          @builder.close_branch
        end
        dropped = @builder.hidden_variable(:copy)
        dropped.write_value(size - kept)
        @builder.repeat(dropped) { remove_end!(:back) }
      end

      # A test of whether any item is nil.
      def any_nil? = @absent.include?(1)

      # A test of whether any item is a number, where items may be nil.
      def any_number? = @absent.include?(0)

      # A test of whether any item is +value+, a number of the Array's kind, where items may be nil.
      def any_equal(value)
        found = @builder.hidden_variable(:copy)
        found.write_value(0)
        wanted = stepped(value)
        @builder.repeat(size, stop_when: found == 1) do |at|
          (!nil_at(at)).open_branch
          (@list[at] == wanted).open_branch
          found.write_value(1)
          @builder.close_branch
          @builder.close_branch
        end
        found == 1
      end

      # The items added up.
      def sum = @list.sum

      # The biggest item (+name+ :max) or the smallest (:min); the Array holds one.
      def extreme(name) = name == :max ? @list.max : @list.min

      # A test of whether any item is +value+, of the Array's kind.
      def include?(value) = or_nil? ? any_equal(value) : @list.include?(number_of(value))

      # --- moving items, for ArrayReorders: no item is let go of or held here ---

      # The item at +from+ put at +to+ as well, what says it is nil with it.
      def move_item(to, from)
        @absent[to] = @absent[from] if @absent
        @tag[to] = @tag[from] if @tag
        @slot_lists.each { |list| list[to] = list[from] }
        @list[to] = @list[from]
      end

      # The numbers of a Template the item at +at+ holds, copied out so a move keeps them.
      def hold_slots(at)
        @slot_lists.each_with_index.map do |list, slot|
          @builder.making_variables_for(slot) { @builder.hidden_variable(:copy) }.tap { |kept| kept.write_value(list[at]) }
        end
      end

      # +held+ (#hold_slots) put at +at+.
      def put_slots(at, held) = held.each_with_index { |number, index| @slot_lists[index][at] = number }

      # The number that says the item at +at+ is nil, put at +at+ where the Array may hold nil.
      def put_absent(at, number) = @absent[at] = number

      # +number+, the number of an item, put at +at+.
      def put_number(at, number) = @list[at] = number

      # The items put in order, the smallest first, or the biggest first with +biggest_first+: the
      # list's own insertion sort (DSL::List#sort!, DSL::List#sort_biggest_first!).
      def sort_numbers!(biggest_first: false) = biggest_first ? @list.sort_biggest_first! : @list.sort!

      # Are the items a list of their own, which the list sort can put in order?
      def sorts_by_list? = true

      # The list of the items' numbers, as the build keeps it; the list sort works on it.
      def items_list_name = @list.name

      # The last item dropped.
      def drop_last = [@list, @absent, @tag, *@slot_lists].compact.each(&:pop)

      # The number kept for the item at +at+, as the build keeps it: the byte beside it says what
      # it is.
      def item_number_at(at)
        number = @list[at]
        made_at_other_scale? ? DSL::Value.new(@builder, number.tap(&:discard!).node, fraction_bits: kept_fraction_bits) : number
      end

      # The byte that says whether the item at +at+ is true or false, a whole number or nil, where
      # the Array holds either.
      def tag_at(at) = @tag[at]

      # An item of an Array that mixes kinds: its +number+, the byte that says its kind in +tag+,
      # and the numbers of its words in +slots+. +nilable+ says that +tag+ may say nil.
      def mixed_item(number, tag, slots, nilable: mixed_nil?)
        words = mixed_words? ? @words.compact.dup.freeze : nil
        # What the read gives may be asked of each String known here, and another given on a later
        # line is one it must be asked of too.
        note_consumed if words
        Kinds::Mixed.new(@builder, number, tag, nilable: nilable, words: words, source: self, symbol: mixed_symbol?,
                                                fraction: mixed_fraction?, slots: slots)
      end

      # +number+, the byte beside an item, put at +at+.
      def put_tag(at, number) = @tag[at] = number

      # The items from +count+ on dropped.
      def truncate(count)
        dropped = @builder.hidden_variable(:copy)
        dropped.write_value(size - count)
        @builder.repeat(dropped) { drop_last }
      end

      private

      # What the list beside the items holds for +value+: 1 for nil.
      def absent_number(value) = value.is_a?(Kinds::OrNil) ? value.absent : (value.nil? ? 1 : 0)

      # The number kept for +value+: a flag or a Symbol as the byte that stands for it. +place+ is the line that needed the Array.
      def self.number_of(builder, value, place)
        case value
        when Kinds::OrNil, Kinds::Mixed then value.handle
        when true then 1
        when false then 0
        when Symbol then builder.state_number(value, place)
        when String then builder.words_number(value, place)
        when Kinds::State, Kinds::Words then value.handle
        when DSL::Condition
          builder.consume_condition(value)
          DSL::Value.new(builder, value.node)
        when Kinds::Choice then value.handle
        else Kinds.read_only_handle?(value) ? builder.choices.number_of(value) : value
        end
      end

      # +value+ as an item of an Array of fractions that whole numbers are given to: a whole number is the fraction it equals.
      def as_fraction(value)
        # A fraction given to whole numbers is kept in the next build, which holds fractions: this
        # one is thrown away.
        return 0 if @kind == :number && !mixed? && Kinds::Variable.fraction_value?(value)
        return value unless @kind == :fraction && !mixed?

        case value
        when Integer then Float(value)
        when DSL::Value then Kinds.of(value) == :number ? value.to_f : value
        when Kinds::OrNil then value.kind == :number ? Kinds::OrNil.new(:fraction, value.handle.to_f, absent: value.absent) : value
        else value
        end
      end

      # The raw number a fraction is kept as beside a byte that says it is one (Kinds::Mixed):
      # known, or worked out.
      private def raw_fraction(value)
        return DSL::Fraction.scale(value, DSL::Fraction::DEFAULT_BITS) if value.is_a?(Float)

        unless value.fraction_bits == DSL::Fraction::DEFAULT_BITS
          refuse!("A fraction of #{value.fraction_bits} bits beside a whole number in one Array,")
        end
        DSL::Value.new(@builder, value.node)
      end

      def number_of(value)
        return raw_fraction(value) if mixed_fraction? && Kinds::Variable.fraction_value?(value)

        refuse_unheld_handle!(value) if @kind == :handle
        note_words_given(value) if words_given?(value)
        return @builder.words_number(Kinds::Template.of_text(value, place).first, place) if Kinds::WordsVariable.template_text?(value)

        ArrayRoom.number_of(@builder, value, place)
      end

      # +value+, a String or a picked one, may be an item from here on. One a line has read an
      # item for makes the game built again knowing it, so each read walks it.
      private def note_words_given(value)
        Kinds::WordsVariable.refuse_growth_from_itself!(place, value, self, @words)
        value.consume! if value.is_a?(Kinds::Words)
        strings = value.is_a?(Kinds::Words) ? value.strings : (value.is_a?(Kinds::Mixed) ? value.words : [value])
        strings = [Kinds::Template.of_text(value, place).first] if Kinds::WordsVariable.template_text?(value)
        strings.each do |words|
          next if @words.include?(words)

          Kinds::WordsVariable.refuse_unending!(place) if @words_being_read.positive?
          @builder.note_words(@site, words) if @words_consumed || words.is_a?(Kinds::Template)
          @words << words
        end
      end

      # The byte that says whether +value+ is true or false or a whole number.
      def tag_of(value)
        return value.tag if value.is_a?(Kinds::Mixed)
        return Kinds::Mixed::NIL if value.nil?
        return Kinds::Mixed::FRACTION if Kinds::Variable.fraction_value?(value)
        return Kinds::Mixed::WORDS if Kinds::WordsVariable.given?(value)
        return Kinds::Mixed::SYMBOL if value.is_a?(Symbol) || value.is_a?(Kinds::State)

        return Kinds::Mixed::NUMBER unless Kinds.of(value) == :flag

        @builder.note_flag_byte
        Kinds::Mixed::FLAG
      end

      # The item at +at+ of an Array that holds true or false and whole numbers, and the byte beside
      # it.
      def read_mixed(at)
        number = item_number_at(at).tap { |item| @builder.nil_answers.note_array_read(item, @array) }.tap(&:discard!)
        mixed_item(number, @tag[at].tap(&:discard!), slots_at(at))
      end

      # What a read of the number +item+ gives: the test of a flag, the Symbol of a state, or the number.
      def item_of(item, at = nil)
        case kind
        when :flag then DSL::Condition.new(@builder, IR::Build.binop(:!=, item.tap(&:discard!).node, IR::Build.int(0)))
        when :state then Kinds::State.new(handle: item)
        when :words then words_read(item, slots: at ? slots_at(at) : [])
        when :handle then read_handle_choice(item)
        else item
        end
      end

      # +number+, read more than once or after a step that may change what it is worked out from.
      def stepped(number)
        return number unless number.is_a?(DSL::Value) && !number.handle?

        @builder.hidden_variable(:copy, like: number).tap { |kept| kept.write_value(number) }
      end

      def clear_list(list, width)
        emptied = IR::Build.list_new(list.name, [capacity, 1].max, width: width, fast: @settings.fast, empties: true)
        @made << emptied
        @builder.record_statement(emptied)
      end

      # The kind setup's items are, nil where there is none. Refused where they are two kinds, or no
      # numbers.
      def kind_of_items
        @array.each { |item| Fractions.refuse_unkept_place!(item, @place) }
        kinds = @array.compact.map { |item| kind_of_setup_item(item) }.uniq
        refuse!("An Array that holds #{item_words(@array.compact.find { |item| kind_of_setup_item(item).nil? })}, and that the game changes,") if kinds.include?(nil)
        return note_started_mixed_named! if (kinds & %i[words state]).any? && kinds.size > 1 && (kinds - %i[flag number words state]).empty?
        return note_started_mixed! if kinds.sort == %i[flag number]
        return note_started_fractions! if kinds.sort == %i[fraction number]

        refuse!("An Array that holds #{kinds.map { |each| KINDS.fetch(each) }.join(' and ')}, and that the game changes,") if kinds.size > 1
        refuse!("An Array of #{KINDS.fetch(kinds.first)} that also holds nil, and that the game changes,") if NAMED_KINDS.include?(kinds.first) && kinds.first != :words && @array.any?(&:nil?)
        kinds.first
      end

      # The kind of +item+ as setup left it. A number the game works out is a number where the
      # Array keeps a list of its own numbers and each item is one (Places#list_of_own_numbers?).
      private def kind_of_setup_item(item)
        return ArrayRoom.kind_of_item(item) unless given_later?(item)
        return unless @builder.compiled_places.list_of_own_numbers?(@array) && @array.all? { |each| number_of_setup?(each) }

        item.fraction? ? :fraction : :number
      end

      private def number_of_setup?(item) = item.nil? || item.is_a?(Integer) || item.is_a?(Float) || given_later?(item)

      # Is +item+ a number the list is given after the line of setup that works it out: one `rand`
      # drew, one setup writes, or a place's own copy of one worked out from those?
      private def given_later?(item)
        @builder.compiled_places.copied_number?(item) || @builder.held_copy_number?(item)
      end

      # Setup left both true or false and whole numbers in the Array: it holds either, with a byte
      # beside each item that says which (and nil as a third value where it holds one). The game is
      # built again knowing it, and this build, which is thrown away, goes on.
      def note_started_mixed!
        @builder.note_mixed(@site) unless @builder.mixed?(@site)
        @builder.note_mixed_nil(@site) if @array.any?(&:nil?) && !@builder.mixed_nil?(@site)
        :number
      end

      # Setup left whole numbers beside fractions in the Array: its items are fractions from the
      # next build on, which this build, thrown away, goes on without.
      def note_started_fractions!
        @builder.note_items_fractions(@site) unless @builder.items_fractions?(@site)
        :fraction
      end

      # Setup left Strings or Symbols beside true or false or whole numbers in the Array: the game
      # is built again knowing it, and this build, which is thrown away, goes on.
      def note_started_mixed_named!
        kinds = @array.compact.map { |item| ArrayRoom.kind_of_item(item) }
        @builder.note_mixed_words(@site) if kinds.include?(:words) && !@builder.mixed_words?(@site)
        @builder.note_mixed_symbol(@site) if kinds.include?(:state) && !@builder.mixed_symbol?(@site)
        @builder.note_mixed_nil(@site) if @array.any?(&:nil?) && !@builder.mixed_nil?(@site)
        :number
      end

      # How a refusal names an item setup left in the Array: a number the game works out is that, whatever whole number it would be.
      def item_words(item) = item.is_a?(DSL::Value) ? "a number the game works out" : Kinds::Variable.class_words(item)

      def refuse_start_past_capacity!
        return if @array.size <= capacity

        raise Refused.at(@place, "An Array that setup put #{@array.size} items in, past its `capacity: #{capacity}`,",
                         why: "The console sets aside room for #{capacity} items.",
                         fix: "To fix this, give `Array.new` a capacity of #{@array.size} or more.")
      end

      # A fraction is kept in sixteen bits below the point, so a narrow item would drop its whole part.
      def refuse_narrow_fractions!
        return if @kind == :number || @settings.width == :word

        raise Refused.at(@place, "An Array of fractions with `width: :#{@settings.width}`",
                         why: "A fraction fills a whole word.", fix: "To fix this, remove `width:` from its `Array.new`.")
      end

      def refuse!(what) = raise(Refused.not_built_yet(@place, what))

      # The width an item is kept in: a byte for a flag or a Symbol, as the `width:` the Array was given for a number.
      def item_width
        return :half if @kind == :handle

        return @builder.words_width if words?
        # An item may be a String's number beside a number, so it keeps the room a number does.
        return :word if mixed_words? || mixed_fraction?

        NAMED_KINDS.include?(@kind) ? :byte : @settings.width
      end

      # The list set aside, holding what setup left in the Array before the game starts.
      def declare
        refuse_start_past_capacity!
        refuse_narrow_fractions!
        name = @builder.compiled_array_name(@label, @array, @place)
        @builder.note_collection_line(name, @settings.line) if @settings.line
        items = start_numbers
        filled = items.size == capacity && !@sized && items.uniq.one? && !(DSL::Value === items.first) ? items.first : nil
        @list = declare_with_items(name, items, filled, width: item_width, holds: @kind == :fraction ? 0.0 : nil)
        note_width_choice
        declare_absent if or_nil?
        declare_tag if mixed?
        declare_slots
      end

      # `width:` makes the items narrower only where they are whole numbers and nothing else.
      private def note_width_choice
        @builder.note_fixed_width(@list.name) unless @kind == :number && !mixed_words? && !mixed_fraction?
      end

      # The lists beside the items that hold the numbers of words with numbers in them (a
      # Kinds::Template), one for each number the most of them has.
      def declare_slots
        return unless words? || mixed_words?

        (@slot_lists.size...slot_count).each do |at|
          items = @array.map { 0 }
          filled = items.size == capacity && !@sized ? 0 : nil
          @slot_lists << declare_with_items(:"#{@list.name}_slot#{at}", items, filled, width: :word)
        end
      end

      # The list +name+, made at power-on holding +items+: full of +filled+ where that is one item filling the room,
      # pushed in turn otherwise. The list belongs to the parts setup made the Array in, and `start_over` of one
      # makes it again with the same pushes (PerFrameVerbs#note_list_start_pushes).
      def declare_with_items(name, items, filled, width:, holds: nil)
        main = @list.nil?
        made_list = @builder.with_part_owners(@part_owners) do
          @builder.record_at_boot do
            list = @builder.declare_list(name, capacity: [capacity, 1].max, width: width, fast: @settings.fast, holds: holds, full_of: filled)
            @made << @builder.statement_mark.last
            pushed = @builder.statement_mark
            push_start_items(list, items) unless filled
            @builder.note_list_start_pushes(list.name, @builder.recorded_after(pushed).dup)
            list
          end
        end
        note_beside_items(made_list.name) unless main
        @builder.compiled_places.note_array_list(@array, made_list.name, main: main)
        made_list
      end

      # The list +name+, kept beside the items, is part of the Array where a message counts or names
      # it.
      private def note_beside_items(name)
        @builder.note_array_part(name, @builder.collections_from_arrays.fetch(@list.name).to_s)
      end

      # Pushes +items+ on to +list+. A number `rand` drew, one setup writes or one worked out from
      # them is pushed as 0 and stored after the line that gives it (SetupWrites#at_boot), so the
      # items keep their places.
      private def push_start_items(list, items)
        later = items.map { |item| given_later?(item) }
        items.each_with_index { |item, at| list.push(later[at] ? zero : item) }
        items.each_with_index { |item, at| list[at] = item if later[at] }
      end

      # The numbers the list starts with: setup's items, nil a number of no meaning.
      def start_numbers = @array.map { |item| item.nil? ? (NAMED_KINDS.include?(@kind) ? nil_number : zero) : start_number(item) }

      # The number the list starts with for +item+, one setup left: a fraction beside whole numbers
      # is kept as its raw number (Kinds::Mixed), and a whole number among fractions is the fraction
      # it equals.
      private def start_number(item)
        return number_of(item) if NUMBERED_KINDS.include?(ArrayRoom.kind_of_item(item)) || (mixed_fraction? && item.is_a?(Float))
        return Float(item) if @kind == :fraction && item.is_a?(Integer)

        item
      end

      # The list beside the items that says which are true or false and which whole numbers.
      def declare_tag
        items = @array.map { |item| tag_of(item) }
        filled = items.size == capacity && !@sized && items.uniq.one? ? items.first : nil
        @tag = declare_with_items(:"#{@list.name}_kind", items, filled, width: :byte)
      end

      # The list beside the items that says which are nil.
      def declare_absent
        items = @array.map { |item| item.nil? ? 1 : 0 }
        filled = items.size == capacity && !@sized && items.uniq.one? ? items.first : nil
        @absent = declare_with_items(:"#{@list.name}_is_nil", items, filled, width: :byte)
      end

      def zero = @kind == :fraction ? 0.0 : 0
    end
  end
end
