# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A frozen Array of records (Data, or Structs frozen in setup) that per-frame code reads at a place it works out,
    # mixed into Walk: one table in the cartridge for each field, the job games do by hand as a table per field.
    #
    # ### What a record read is
    #
    # `STATES[s]` gives an object kept by value (Kinds::Made) whose every field is the entry of that field's table at
    # the place: `STATES[s].ticks` is one read of one table, as `ticks_table[s]` written by hand is. A field no line
    # reads is no read on the console, and its table is never put in the cartridge (ArrayTables#statements). The
    # object is a Made like any other, so its own methods are walked, `==` compares its members, and a place keeps it
    # as its fields; each field is read where Ruby read the record (Order), so a place that changes after the read
    # leaves the record as it was.
    #
    # ### Which Arrays
    #
    # Every item a record of one class, frozen so that no line can change one, and every field a whole number, a
    # fraction, a flag, a Symbol or nil: what a table holds (ArrayTable::KINDS). An Array the game changes is kept in
    # memory instead (ArrayCalls), and a field that holds anything else is refused, naming it.
    module ArrayRecords
      private

      # Is +array+, one the game only reads, an Array of records of one class that a table for each field can hold?
      # One that holds anything else is left to the tables of plain values, which refuse it.
      def record_array?(array)
        # A class in a room keeps its setup objects in slots, which every name for one reaches (Making#slot_of_setup_object).
        !array.empty? && array.all? { |item| record?(item) } && !@builder.room_class?(array.first.class)
      end

      def record?(item) = (item.is_a?(Data) || (item.is_a?(Struct) && item.frozen?)) && !played?(item) && Kinds::MadeVariable.keepable?(item)

      # The record of +array+ at +given+, a place the game works out, read by the call at +node+ named +name+; nil
      # where the build knows there is none.
      #
      # A place past the end is Ruby's nil. Where a build found the game asks the read for nil
      # (NilAnswers), the next keeps the record beside a flag that says whether there is one
      # (#read_record_or_nil), so only a tested read pays for it; any other read past the end stops
      # the game, in words.
      def read_record(node, array, given, name)
        tables = record_tables(node, array)
        first = tables.values.first
        site = nil_answer_site(node, name)
        if @builder.nil_answer_site?(site) && !sure_place?(first, given)
          return read_record_or_nil(node, array, tables, given).tap do |record|
            record.nil_spot ||= site if record.is_a?(Kinds::Made)
          end
        end

        at = array_place(node, first, given) { |ends| no_record_message(node, name, ends) } or return nil
        record_at(array, tables, stepped_place(at)).tap { |record| record.nil_spot = site unless sure_place?(first, given) }
      end

      # What `fetch` at +node+ reads a record of +array+ from: the tables `[]` reads.
      def source_of_record(node, array)
        tables = record_tables(node, array)
        ArrayCalls::ItemSource.new(room: tables.values.first, kind: array.first.class, reader: ->(at) { record_at(array, tables, stepped_place(at)) })
      end

      # The record at +given+ if there is one, else nil, as a place that holds a record and a flag.
      def read_record_or_nil(node, array, tables, given)
        refuse_nil_field!(node, array)
        first = tables.values.first
        start = Kinds::Made.new(array.first.class, Kinds::MadeVariable.fields_of(array.first))
        held = @builder.noting_lasting_places { Kinds::MadeVariable.absent(@builder, :record, Kinds::MadeKind.of(start), nil) }
        # The place keeps what the last pass wrote, so it starts as nil on every pass.
        held.write_absent(1)
        inside, at = place_in_array(node, first, given)
        inside.open_branch
        held.write(record_at(array, tables, stepped_place(at)), place(node))
        @builder.close_branch
        held.read
      end

      def refuse_nil_field!(node, array)
        field = Kinds::MadeVariable.fields_of(array.first).each_key.find { |name| array.any? { |record| Places.field_start(record, name).nil? } }
        return unless field

        refuse_not_built!(node, "An Array of records whose `#{field.to_s.delete('@')}` may be nil, read at a place that may be past the end,")
      end

      # The record of +array+, walked as the game plays, on round +at+.
      def walked_record(node, array, at) = record_at(array, record_tables(node, array), at)

      def record_at(array, tables, at)
        fields = tables.transform_values { |table| table.read(at).tap { |value| discard_unread(value) } }
        Kinds::Made.new(array.first.class, fields).tap(&:read_from_records!)
      end

      # The words of the stop at the read of a record by +name+ at +node+, past either end, where
      # the game does not test for nil.
      def no_record_message(node, name, ends = nil)
        list = array_named(node)
        read = read_written(node, list, name)
        happened, test = if @ruby_compiler_key_read
                           [no_key_words(list, read), "the key first (#{key_test(node, list)})"]
                         elsif !ArrayCalls::PLACE_READS.include?(name)
                           ["`#{list}` is empty, so `#{read}` gives nil in Ruby.", "first (`unless #{list}.empty?`)"]
                         else
                           ["`#{list}` has no such item, so `#{read}` gives nil in Ruby.", "the index first (#{index_test(node, list, ends)})"]
                         end
        untested_read_message(node, happened, "test the answer for nil (`if (item = #{read})`), or test #{test}.")
      end

      # A field read where the record is and used, or never: nothing is pending until a line uses it.
      def discard_unread(value)
        case value
        when Kinds::OrNil then nil # ArrayTable#read leaves nothing pending
        when Kinds::State then unused_until_asked(value.handle)
        else unused_until_asked(value)
        end
      end

      # The table of each field of +array+'s records, by the field's name, as the line at +node+ reads them.
      def record_tables(node, array)
        refuse_record_classes!(node, array)
        @builder.array_tables.note_read(array, place(node))
        fields = Kinds::MadeVariable.fields_of(array.first).keys
        refuse_not_built!(node, "An Array of records with no fields, read at a place the game works out,") if fields.empty?

        fields.to_h do |field|
          column = array.map { |record| Places.field_start(record, field) }
          kind = record_field_kind(node, array, field, column)
          [field, @builder.array_tables.of(column, written_field(node, field), place(node)) { kind }]
        end
      end

      def refuse_record_classes!(node, array)
        classes = array.map(&:class).uniq
        return if classes.one?

        refuse_not_built!(node, "An Array that holds #{classes.first(2).map { |kind| Kinds::Variable.kind_words(kind) }.join(' and ')}, #{ArrayCalls::READ_AT_PLACE},")
      end

      # The kind of the field +field+ of each record, whose values are +column+, nil aside.
      def record_field_kind(node, array, field, column)
        items = column.compact
        other = items.find { |item| !ArrayTable::KINDS.key?(Kinds.of(item)) || played?(item) }
        kinds = items.map { |item| Kinds.of(item) }.uniq
        held = other ? Kinds::Variable.class_words(other) : kinds.map { |kind| ArrayTable::KINDS.fetch(kind) }.join(" and ")
        if other || kinds.size > 1
          refuse_not_built!(node, "An Array of #{Kinds::Variable.kind_words(array.first.class).sub(/\A(a|an) /, '')} records whose " \
                                  "`#{field.to_s.delete('@')}` holds #{held}, #{ArrayCalls::READ_AT_PLACE},")
        end
        kinds.first || :number
      end

      # How a table of one field is named: by the Array as the line wrote it, and the field.
      def written_field(node, field) = "#{written_array(node)[/\w+/] || 'records'}_#{field.to_s.delete('@')}"
    end
  end
end
