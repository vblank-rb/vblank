# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The kinds of value a played place holds, and the variable that holds each on the console.
    #
    # A place takes its kind from the first value it is given: a whole number or a fraction is a
    # number, true, false or a test is a flag (1 or 0), and a Symbol is a state, a number for each
    # name, given while building. A place given a value of another kind later is a tagged value,
    # which the compiler does not build yet, so it is refused rather than answered otherwise than
    # Ruby.
    module Kinds
      # A value the game works out as it plays: a number or a test (DSL::Value, DSL::Condition).
      def self.played?(value) = value.is_a?(DSL::Value) || value.is_a?(DSL::Condition)

      # The kind of +value+ (:number, :flag or :state), or nil for a value no place holds yet.
      def self.of(value)
        case value
        when DSL::Condition, true, false then :flag
        when DSL::Value then value.boolean? ? :flag : :number
        when Integer, Float then :number
        when Symbol then :state
        end
      end

      # A variable that holds one place's value on the console, of one kind.
      class Variable
        attr_reader :kind, :handle

        # +handle+ is the variable's DSL::Value; +kind+ what it holds (Kinds.of).
        def initialize(builder, handle, kind)
          @builder = builder
          @handle = handle
          @kind = kind
        end

        # A new variable named +name+ (or a free name like it), holding values of +value+'s kind,
        # set to +value+ where it is written.
        def self.made(builder, name, value, place)
          kind = Kinds.of(value) or refuse_unknown_kind!(value, place)
          handle =
            case value
            when DSL::Value then builder.hidden_variable(:copy, like: value)
            when DSL::Condition then builder.var(builder.reserve_free_variable_name(name), false)
            else builder.var(builder.reserve_free_variable_name(name), value)
            end
          new(builder, handle, kind).tap { |made| made.write(value, place) }
        end

        # The variable a place of setup holding +start+ is, starting from +start+ at power-on: the
        # variable itself where +start+ is a `var` handle.
        def self.started(builder, name, start, place)
          return new(builder, start, start.boolean? ? :flag : :number) if start.is_a?(DSL::Value) && start.handle?

          kind = Kinds.of(start) or refuse_unknown_kind!(start, place)
          new(builder, builder.var(builder.reserve_free_variable_name(name), start), kind)
        end

        # What a read of the place gives: a number's handle, a flag's test, a state's handle.
        def read
          return @handle unless @kind == :flag

          DSL::Condition.new(@builder, IR::Build.binop(:!=, @handle.node, IR::Build.int(0)))
        end

        # +value+ written into the place, refused where it is of another kind.
        def write(value, place)
          refuse_other_kind!(value, place) unless Kinds.of(value) == @kind
          case value
          when DSL::Condition
            @builder.consume_condition(value)
            @builder.store!(@handle.name, value.node)
          when true, false then @handle.store!(value ? 1 : 0)
          else @handle.store!(value)
          end
          self
        end

        def increase!(amount) = @handle.increase!(amount)
        def decrease!(amount) = @handle.decrease!(amount)

        def self.refuse_unknown_kind!(value, place)
          article = value.class.name.to_s.match?(/\A[AEIOU]/) ? "an" : "a"
          raise Refused.not_built_yet(place, "A place that holds #{article} #{value.class} and that the game changes")
        end

        private

        def refuse_other_kind!(_value, place)
          raise Refused.not_built_yet(place, "A local given a value of another kind than it started with")
        end
      end
    end
  end
end
