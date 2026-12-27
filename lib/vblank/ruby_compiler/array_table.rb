# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # An Array that per-frame code never changes, read at a place the game works out: a table in the
    # cartridge, holding what setup had put in the Array when the line was met. It answers a read as
    # ArrayRoom does for an Array the game changes.
    #
    # ### One the game changes after all
    #
    # A line met later may change the Array, through any name for it. That build notes the Array as changed
    # (Places::ArrayKey), and the build that follows reads its room from the start, so no build that stands
    # reads a table of it (Walk#changing_array_room, PerFrameVerbs#refuse_changed_tables!).
    #
    # ### What an item is in the table
    #
    # A whole number as it is, and a fraction as the console keeps one. true is 1 and false 0, and a Symbol the
    # number the game gave its name. nil beside these is a number no item has (Kinds::OrNil); beside
    # numbers, a second table says which items are nil.
    class ArrayTable
      # The kinds of item a table holds, and how a refusal names them.
      KINDS = { number: "whole numbers", fraction: "fractions", flag: "true or false", state: "Symbols", words: "Strings" }.freeze

      # The kinds that keep nil as a number of their own, so that a place past the end gives it at no cost. Ruby's
      # test of a flag or a Symbol takes nil as it takes any other, so no such read stops the game.
      NIL_IN_ITEM = %i[flag state words].freeze

      # Ruby's own Array, and the kind of its items that are not nil.
      attr_reader :array, :kind

      # How a message names the Array, as the line wrote it.
      attr_reader :written

      # +items+ is the table of what the items hold (ArrayTables::Contents), and +absent+ of which are nil, or nil.
      # +holds_nil+ is whether any item is nil.
      def initialize(builder, array, kind, items:, absent:, holds_nil:, written:)
        @builder = builder
        @array = array
        @kind = kind
        @items = items
        @absent = absent
        @written = written
        @or_nil = holds_nil && kind != :words
        @words = array.uniq if kind == :words
      end

      def empty_for_good? = false
      def or_nil? = @or_nil

      # An Array of true or false and whole numbers is an ArrayRoom alone (ArrayRoom#mixed?).
      def mixed? = false
      def words? = @kind == :words
      def handles? = false
      def mixes_with?(_value) = false
      def known_size = @array.size
      def size = @array.size

      # Does a read past either end give nil whatever the game does with it?
      def nil_in_item? = NIL_IN_ITEM.include?(@kind)

      # What stands for nil in the number of an item, where the kind keeps it there.
      def nil_number
        return Kinds::OrNil::NIL_FLAG if @kind == :flag

        @kind == :words ? @builder.words_number(nil, nil) : @builder.nil_state_number
      end

      # The Symbols an item may be.
      def names = @array.grep(Symbol).uniq

      # The item at +at+, a place in the Array.
      def read(at)
        return Kinds::OrNil.new(@kind, read_number(at).tap(&:discard!), absent: @absent && absent_at(at)) if @or_nil

        number = read_number(at)
        case @kind
        when :flag then DSL::Condition.new(@builder, IR::Build.binop(:!=, number.tap(&:discard!).node, IR::Build.int(0)))
        when :state then Kinds::State.new(handle: number)
        when :words then words_read(number)
        else number
        end
      end

      # The item numbered +number+: one of the Strings the Array holds, and nil where
      # +with_nil+, a place past the end. The number is copied once, since a read walks
      # its call once for each String.
      def words_read(number, with_nil: false, slots: [])
        strings = with_nil ? [*@words, nil].uniq : @words
        kept = number
        if number.is_a?(DSL::Value) && !number.handle?
          kept = @builder.hidden_variable(:copy, like: number)
          kept.write_value(number)
        end
        Kinds::Words.new(handle: kept, strings: strings.dup.freeze, source: self)
      end

      # No String is given to a table, so a read worked out into a call changes nothing here.
      def note_consumed; end

      # Runs the block, which works out a call from a read of an item.
      def while_read = yield

      # The number of the item at +at+, whatever says it is nil.
      def read_number(at)
        @items.entry(@builder, at).tap { |number| @builder.state_names.note_read(number, names) if @kind == :state }
      end

      # What says whether the item at +at+ is nil: 1 where it is.
      def absent_at(at) = @absent.entry(@builder, at).tap(&:discard!)

      # A table holds no words with numbers in them: none of the numbers a Template keeps.
      def slot_holders = []

      def slots_at(_at) = []
    end

    # The tables of a build (ArrayTable), one for each run of values however many Arrays and names hold it. One
    # that no line of the finished program reads, since what read it was taken back, is none of the game's.
    class ArrayTables
      # A table in the cartridge: its name, its +values+ as the console keeps them, and how many of the low
      # bits of each hold a fraction, or nil.
      Contents = Data.define(:name, :values, :fraction_bits) do
        # The entry at +at+, a place in the table as the walk has proven or tested.
        def entry(builder, at)
          DSL::Value.new(builder, IR::Build.table_get(name, DSL::Value.node_for(at), in_range: true), fraction_bits: fraction_bits)
        end

        # The narrowest entry that holds every value, as [its width, whether it is signed].
        def keeping
          signed = values.min.negative?
          width = IR::Build::ELEMENT_BYTES.keys.find { |each| fits?(each, signed) }
          [width, signed]
        end

        private def fits?(width, signed)
          bits = IR::Build::ELEMENT_BYTES.fetch(width) * 8
          values.minmax.all? { |value| signed ? value.between?(-(1 << (bits - 1)), (1 << (bits - 1)) - 1) : value < (1 << bits) }
        end
      end

      def initialize(builder)
        @builder = builder
        @contents = {}
        @below = {}
        @read = {}.compare_by_identity
        @made = {}.compare_by_identity
      end

      # The table of +array+ as it is now, as the line at +place+ reads it, named there as +written+. The block
      # gives the kind of its items, nil aside, or refuses them.
      def of(array, written, place)
        @read[array] ||= place
        made = @made[array]
        # Setup may have changed the Array since another line read it.
        made = @made[array] = make(array, yield, written, place) unless made&.held.eql?(array)
        ArrayTable.new(@builder, array, made.kind, written: written,
                                                   items: made.items, absent: made.absent, holds_nil: made.holds_nil)
      end

      # What was made of an Array: what it +held+, its +kind+, its tables, and whether it holds nil.
      Made = Data.define(:held, :kind, :items, :absent, :holds_nil)

      # Each Array a line of this build reads as a table, with the first place that does.
      def arrays_read = @read

      # +array+ is read as tables at +place+, one for each field of its records (ArrayRecords).
      def note_read(array, place) = @read[array] ||= place

      # The number that every entry of the table named +name+ is below, where it is one of these and none is
      # below 0, or nil.
      def entries_below(name) = @below[name]

      # The numbers of each table, by its name.
      def numbers_by_name = @contents.each_value.to_h { |contents| [contents.name, contents.values] }

      # The statements that set aside each table that +read+, the names of the tables the program reads, names.
      def statements(read)
        @contents.each_value.select { |contents| read.include?(contents.name) }.map do |contents|
          width, signed = @builder.shortcuts.proved(:narrow_tables) { contents.keeping } || [:word, true]
          IR::Build.table(contents.name, contents.values, width: width, signed: signed)
        end
      end

      private

      def make(array, kind, written, place)
        label = written[/\w+/] || "items"
        holds_nil = array.any?(&:nil?)
        nil_beside = !ArrayTable::NIL_IN_ITEM.include?(kind) && holds_nil
        Made.new(held: array.dup.freeze, kind: kind, items: contents(array.map { |item| number_of(item, kind, place) }, kind, label),
                 absent: nil_beside ? contents(array.map { |item| item.nil? ? 1 : 0 }, :number, label) : nil, holds_nil: holds_nil)
      end

      def contents(values, kind, label)
        bits = kind == :fraction ? DSL::Fraction::DEFAULT_BITS : nil
        @contents.fetch([values, bits]) do |key|
          name = :"__array_#{label}_#{@contents.size + 1}"
          @below[name] = values.max + 1 unless values.min.negative?
          @contents[key] = Contents.new(name: name, values: values.freeze, fraction_bits: bits)
        end
      end

      def number_of(item, kind, place)
        case item
        when nil then ArrayTable::NIL_IN_ITEM.include?(kind) ? nil_number(kind, place) : 0
        when true then 1
        when false then 0
        when Symbol then @builder.state_number(item, place)
        when String then @builder.words_number(item, place)
        when Float then kept_number(item, place) { DSL::Fraction.scale(item, DSL::Fraction::DEFAULT_BITS) }
        else kept_number(item, place) { item }
        end
      end

      def nil_number(kind, place)
        return Kinds::OrNil::NIL_FLAG if kind == :flag

        kind == :words ? @builder.words_number(nil, place) : @builder.nil_state_number
      end

      def kept_number(item, place)
        kept = item.finite? ? yield : nil
        return kept if kept&.between?(IR::Int32::MIN, IR::Int32::MAX)

        raise Refused.at(place, "An Array that holds #{item}, a number past the biggest the console keeps, read at a place the game works out,",
                         why: "The console keeps a #{item.is_a?(Float) ? "fraction below 32768" : 'whole number in 32 bits'}.",
                         fix: "To fix this, use a smaller number in the Array.")
      end
    end
  end
end
