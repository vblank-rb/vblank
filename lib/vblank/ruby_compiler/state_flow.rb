# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # Which Symbols a variable may hold, followed back through the finished program: the numbers
    # written into it, into each variable it is given from, and into each Array it is read out of.
    # A field of the things in an Array is such an Array of its own, so this finds the names a
    # field is given by every `new`, `<<` and `d.color =`, where StateNames follows variables only.
    #
    # It reads the whole program, so it is asked once every body is built. A write it does not
    # read makes the answer unknown, never a shorter list of names.
    #
    # A field is one Array for every thing of a class, so two Arrays of one Struct share it, and a
    # name one of them gives is taken as one the other can hold.
    #
    # Method: points-to analysis by inclusion (Andersen, 1994), asked backwards of the finished
    # program (docs/research/ruby-compiler-prior-art.md, 3).
    class StateFlow
      include IR::PureValues

      # The most pairs of known numbers a sum is worked out for.
      MOST_PAIRS_WORKED_OUT = 1024

      # +numbers+ is every number the variable may hold, or nil where it may hold any. +literals+
      # is each number a line writes into an Array as it stands, with the statement that does.
      Trace = Data.define(:numbers, :literals)

      Literal = Data.define(:number, :statement)

      # The Array statements that put no value of their own in, so they change no name it holds.
      KEEPS_THE_VALUES = %i[list_drop list_sort list_get list_len].freeze

      # +statements+ are the program and what runs before it. +zero_filled+ are the Arrays filled
      # with nought only so that the console holds no old number: each place is written before it
      # is read. +unread+ are the statements that start a variable a line writes before any line
      # reads it, so what they put there is no name it holds.
      # The block says whether a statement runs only where a test of the game's own lets it.
      # +tables+ are the numbers of each table in the cartridge, by its name, for a number read
      # from one. A table that is not there may hold any.
      def initialize(statements, zero_filled, tables: {}, unread: {}, &tested)
        @unread = unread
        @tested = tested
        @tables = tables
        @zero_filled = zero_filled
        @statements = statements
      end

      # Every number the value +node+ may be, or nil where it may be any. A sum worked out from
      # numbers that are known, such as a color made from one the game picks, is known too.
      def numbers_of(node)
        return value_numbers(node, Set.new, []) unless node.kind == :binop

        lhs = numbers_of(node.lhs) or return
        rhs = numbers_of(node.rhs) or return
        return if lhs.size * rhs.size > MOST_PAIRS_WORKED_OUT

        lhs.to_a.product(rhs.to_a).to_set { |left, right| eval_binop(node.op, left, right) }
      end

      def trace(variable)
        literals = []
        Trace.new(numbers: variable_numbers(variable, Set.new, literals), literals: literals)
      end

      private

      # The writes of each variable, and of each Array, by its name. They are filed at the first
      # question that follows a write: a number read from a table needs none of them.
      def variable_writes
        file_program unless @variable_writes
        @variable_writes
      end

      def list_writes
        file_program unless @list_writes
        @list_writes
      end

      def file_program
        @variable_writes = Hash.new { |writes, name| writes[name] = [] }
        @list_writes = Hash.new { |writes, name| writes[name] = [] }
        @statements.each { |statement| statement.walk.each { |node| file_writes(node) } }
      end

      # +node+ under each variable and each Array it names and does not only read.
      def file_writes(node)
        return if node.kind == :var_ref || @unread.key?(node)

        node.class.tags.each do |operand, tag|
          next unless tag == :name || tag == :list

          name = node.operand_named(operand) or next
          (@variable_writes[name] << node) unless IR::Movement::ONLY_READ.fetch(node.kind, []).include?(operand)
          (@list_writes[name] << node) unless KEEPS_THE_VALUES.include?(node.kind)
        end
      end

      def variable_numbers(name, seen, literals)
        return Set.new unless seen.add?([:variable, name])

        writes = variable_writes.fetch(name, [])
        return nil if writes.empty? || writes.any? { |node| node.kind != :set }

        # A local given again under a test of the game's, as `c = d.color if c == :none` is, holds
        # what that test chose, so the names it was first given are not warned of.
        literals = [] if writes.any? { |node| copied_under_test?(node) }
        union(writes.map { |node| value_numbers(node.value, seen, literals) })
      end

      def list_numbers(name, seen, literals)
        return Set.new unless seen.add?([:list, name])

        union(list_writes.fetch(name, []).map { |node| write_numbers(node, seen, literals) })
      end

      def write_numbers(node, seen, literals)
        case node.kind
        when :list_push, :list_set, :list_fill
          literals << Literal.new(number: node.value.value, statement: node) if node.value.kind == :int
          value_numbers(node.value, seen, copied_under_test?(node) ? [] : literals)
        when :list_new
          node.full_of && !@zero_filled.include?(node.name) ? Set[node.full_of] : Set.new
        end
      end

      # Is +node+ a copy of one place into another that the game tests before it makes, as
      # `d.color = d.next_color unless d.next_color == :none` is? The names that reach a draw only
      # through it are no mistake to warn of.
      def copied_under_test?(node) = node.value.kind != :int && @tested.call(node)

      def value_numbers(value, seen, literals)
        case value.kind
        when :int then Set[value.value]
        when :var_ref then variable_numbers(value.name, seen, literals)
        when :list_get then list_numbers(value.name, seen, literals)
        when :table_get then @tables[value.name]&.to_set
        end
      end

      def union(sets) = sets.any?(&:nil?) ? nil : sets.reduce(Set.new, :|)
    end
  end
end
