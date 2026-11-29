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
    class ArrayRoom
      # The room of an Array that the game adds to and gives no `capacity:`. The design's number, with
      # no source yet: what the games keep has not been measured.
      DEFAULT_ROOM = 16

      # The kinds of item an Array can hold, and how a refusal names each.
      KINDS = { number: "whole numbers", fraction: "fractions" }.freeze

      # Ruby's own Array, as setup left it.
      attr_reader :array

      # How a message names the Array: by the place that holds it, as the game writes it (`trail`,
      # `@xs`, `rows[0]`).
      attr_reader :written

      # The kind of every item, :number or :fraction, or nil where the Array is empty and nothing met
      # so far adds to it.
      attr_reader :kind

      # The line that first needed the Array on the console.
      attr_reader :place

      # +array+ is Ruby's own, as setup left it; +label+ its name on the console and
      # +written+ its name in a message; +settings+ what its `Array.new` was given (ArraySettings::Given); +learnt+ the kind of item the game was found to
      # give it, or nil; +sized+ whether per-frame code changes its size. +place+ is the line that first
      # needed it.
      def initialize(builder, array, label:, written:, settings:, learnt:, sized:, place:)
        @builder = builder
        @array = array
        @label = label
        @written = written
        @settings = settings
        @sized = sized
        @place = place
        @added_to = false
        @kind = kind_of_items || learnt
        @list = nil
        # Each statement that makes the list, or makes it empty again: its room grows with what is added.
        @made = []
        declare if @kind
      end

      # The kind of number +item+, one setup left in an Array, is, or nil for anything else.
      def self.kind_of_item(item)
        case item
        when Integer then :number
        when Float then :fraction
        end
      end

      # Does the Array hold nothing on every pass, as far as this build has seen?
      def empty_for_good? = @kind.nil?

      # Is the size one the build knows, and how many items it is?
      def known_size = @sized && !empty_for_good? ? nil : @array.size

      # How many items the Array holds now.
      def size = known_size || @list.length

      # The most items the Array may hold.
      def capacity
        return @settings.capacity if @settings.capacity
        return @array.size unless @added_to

        [DEFAULT_ROOM, @array.size].max
      end

      # Was the room guessed: added to, with no `capacity:` given?
      def guessed? = @added_to && @settings.capacity.nil?

      # The bytes of memory its items take.
      def memory_bytes = capacity * IR::KeptWidths::BYTES.fetch(@settings.width, 4)

      # The name of its list on the console, or nil for one that holds nothing on every pass.
      def list_name = @list&.name

      # The Array's size changes as the game plays. The build that finds it is run again knowing it
      # (Places::ArraySizeKey), so what it recorded with the size known is never played.
      def note_sized! = @sized = true

      # The item at +at+, a place in the Array now: a known one, or one the game works out.
      def read(at) = @list[at]

      # +value+, of the Array's kind, put in the item at +at+.
      def write(at, value)
        @list[at] = value
      end

      # +value+ added at the end, of the kind the Array holds, or is found to hold here.
      def push(value)
        @kind ||= Kinds.of(value)
        declare if @list.nil?
        @added_to = true
        @made.each { |made| made.set_operand(:capacity, capacity) }
        @list.push(value)
      end

      # The item at +from+ (:front or :back) dropped; the Array holds one.
      def drop(from) = from == :front ? @list.shift : @list.pop

      # Every item dropped.
      def clear
        emptied = IR::Build.list_new(@list.name, [capacity, 1].max, width: @settings.width, fast: @settings.fast, empties: true)
        @made << emptied
        @builder.record_statement(emptied)
      end

      # The items added up.
      def sum = @list.sum

      # The biggest item (+name+ :max) or the smallest (:min); the Array holds one.
      def extreme(name) = name == :max ? @list.max : @list.min

      # A test of whether any item is +value+, of the Array's kind.
      def include?(value) = @list.include?(value)

      private

      # The kind setup's items are, nil where there is none. Refused where they are two kinds, or no
      # numbers.
      def kind_of_items
        kinds = @array.map { |item| ArrayRoom.kind_of_item(item) }.uniq
        refuse!("An Array that holds #{Kinds::Variable.class_words(@array.find { |item| ArrayRoom.kind_of_item(item).nil? })}, and that the game changes,") if kinds.include?(nil)
        refuse!("An Array that holds whole numbers and fractions, and that the game changes,") if kinds.size > 1
        kinds.first
      end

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

      # The list set aside, holding what setup left in the Array before the game starts.
      def declare
        refuse_start_past_capacity!
        refuse_narrow_fractions!
        name = @builder.compiled_array_name(@label, @array, @place)
        filled = @array.size == capacity && !@sized && @array.uniq.one? ? @array.first : nil
        @builder.record_at_boot do
          @list = @builder.declare_list(name, capacity: [capacity, 1].max, width: @settings.width, fast: @settings.fast,
                                              holds: @kind == :fraction ? 0.0 : nil, full_of: filled)
          @made << @builder.statement_mark.last
          @array.each { |item| @list.push(item) } unless filled
        end
      end
    end
  end
end
