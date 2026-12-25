# frozen_string_literal: true

module VBlank
  module IR
    # The numbers a list starts with, kept in the cartridge and copied in as one block, instead of
    # a statement for each.
    #
    # Setup is run as Ruby, so an Array of a thousand numbers reaches the program as a thousand
    # pushes, each a few instructions that find the place, store the number and store the length:
    # many times the room the numbers themselves take, and many times the work at the start. A table
    # holds the numbers alone, and one copy moves them into the list, the way the console moves a
    # block of memory, when the game starts and again where `start_over` puts the list back. Lists
    # that start alike share a table, and a list full of one number needs none.
    #
    # Method: a block copy from a table in place of straight-line code, loop re-rolling (Stitt and
    # Vahid, 2005), done on the statements rather than on the machine code.
    class StartTables
      def initialize(program)
        @program = program
        @tables = {}
      end

      def fold!
        above = @program.children.take_while { |statement| statement.kind != :loop }
        fold_statements(@program, above)
        start_over_routines.each { |routine| fold_statements(routine, routine.children.dup) }
      end

      private

      def start_over_routines
        @program.children.select do |node|
          node.kind == :func && Messages::MadeNames.read(node.name)&.first == :start_over
        end
      end

      # Folds each run of statements of +statements+, the statements of +container+, that only
      # declare lists and give lists and variables numbers written in the program. Nothing in such a
      # run reads a list, so a list's numbers may all go in where the first of them did.
      def fold_statements(container, statements)
        statements.select { |node| node.kind == :if }.each { |node| fold_ways(node) }
        statements.chunk { |node| gives_numbers?(node) || nil }.each do |_, run|
          run.each_with_index { |node, at| fold_list(container, node, run.drop(at + 1)) if node.kind == :list_new }
        end
      end

      def fold_ways(node)
        fold_statements(node, node.children.dup)
        fold_statements(node.else, node.else.children.dup) if node.else
      end

      def gives_numbers?(node)
        case node.kind
        when :list_new then true
        when :list_push then !written_number(node.value).nil?
        when :list_set then !written_number(node.value).nil? && node.index.kind == :int
        when :set then node.value.kind == :int
        else false
        end
      end

      # The number +value+ writes, where the program holds it: a number, or two ANDed, which is how
      # a number put in a list of width :unsigned_half is written
      # (Builder#finalize_unsigned_halves). nil for any other.
      def written_number(value)
        return value.value if value.kind == :int
        return unless value.kind == :binop && value.op == :& && value.lhs.kind == :int && value.rhs.kind == :int

        value.lhs.value & value.rhs.value
      end

      # +made+ declares a list, and +after+ is the rest of its run.
      def fold_list(container, made, after)
        numbers = made.full_of.nil? ? [] : Array.new(made.capacity, made.full_of)
        given = []
        after.each do |node|
          next unless node.kind != :set && node.name == made.name
          break unless foldable?(node, numbers, made)

          write_number(numbers, node)
          given << node
        end
        return if given.empty?

        copy_in(container, made, numbers.map { |number| kept_in(number, made.width) }, given)
      end

      # Can the number +node+ gives be worked out into +numbers+, what the list +made+ declares
      # holds by then?
      def foldable?(node, numbers, made)
        case node.kind
        when :list_push then made.full_of.nil? && numbers.size < made.capacity
        when :list_set then node.index.value >= 0 && node.index.value < numbers.size
        else false
        end
      end

      def write_number(numbers, node)
        return numbers << written_number(node.value) if node.kind == :list_push

        numbers[node.index.value] = written_number(node.value)
      end

      # What a slot of a list +width+ wide holds after +number+ is put there: its low bytes, read
      # back with their sign.
      def kept_in(number, width)
        span = 1 << (8 * IR::Build::ELEMENT_BYTES.fetch(width || :word))
        ((number + (span / 2)) % span) - (span / 2)
      end

      # Puts +numbers+ into the list +made+ declares where the statements +given+ did. A list they
      # fill with one number is made full of it instead, which needs no table. Any other stays made
      # as it was: made full here, it would be filled and then copied over.
      def copy_in(container, made, numbers, given)
        if numbers.size == made.capacity && numbers.uniq.one?
          made.set_operand(:full_of, numbers.first)
          return replace(container, given)
        end

        width, signed = narrowest(numbers)
        return unless pays?(numbers.size * IR::Build::ELEMENT_BYTES.fetch(width), given.size)

        declared, table = table_of(numbers, width, signed)
        replace(container, given, declared,
                IR::Build.list_copy(made.name, table: table, at: IR::Build.int(0), count: numbers.size))
      end

      # Is a table of +bytes+ and its copy smaller than +statements+ that push a number each? So no
      # console's cartridge grows by having a table.
      def pays?(bytes, statements)
        console = @program.described_console
        bytes + console.start_table_copy_bytes < statements * console.start_number_statement_bytes
      end

      # The width and sign of the narrowest entries that hold every number of +numbers+, whatever
      # width the list is.
      def narrowest(numbers)
        low, high = numbers.minmax
        signed = low.negative?
        [%i[byte half].find { |each| fits?(each, signed, low, high) } || :word, signed]
      end

      # The table holding +numbers+, as [its declaration where this is the first to hold them, its
      # name]. A table is kept by its numbers, width and sign, so lists that start alike share one.
      def table_of(numbers, width, signed)
        key = [numbers, width, signed]
        return [nil, @tables[key]] if @tables.key?(key)

        name = Messages::MadeNames.make(:start_table, number: @tables.size)
        @tables[key] = name
        [IR::Build.table(name, numbers, width: width, signed: signed), name]
      end

      def fits?(width, signed, low, high)
        bits = 8 * IR::Build::ELEMENT_BYTES.fetch(width)
        return low >= -(1 << (bits - 1)) && high < (1 << (bits - 1)) if signed

        high < (1 << bits)
      end

      # Takes the statements +given+ out of +container+, and puts +added+ where the first was.
      def replace(container, given, *added)
        children = container.children
        at = children.index { |node| node.equal?(given.first) }
        gone = given.to_h { |node| [node, true] }.compare_by_identity
        children.reject! { |node| gone.key?(node) }
        added.compact.each_with_index { |node, offset| container.insert_child(at + offset, node) }
      end
    end
  end
end
