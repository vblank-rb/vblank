# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The kinds of value a played place holds, and the variable that holds each on the console.
    #
    # A place takes its kind from the first value it is given: a whole number is a number, a
    # fraction a fraction, true, false or a test is a flag (1 or 0), and a Symbol is a state, kept
    # as the number the game gave its name while building (State). A place given a value of another
    # kind later is a tagged value,
    # which the compiler does not build yet, so it is refused rather than answered otherwise than
    # Ruby.
    module Kinds
      # The most Symbols one game's states may name: a state is kept in a byte.
      MOST_STATE_NAMES = IR::KeptWidths.highest(:byte) + 1

      # A Symbol the game works out as it plays: a place of the state kind, read. Its handle holds
      # the number the game gave the name it holds (PerFrameVerbs#state_number), one numbering for
      # the whole game, so two places holding one name hold one number. To Ruby it is a Symbol and
      # never a number: `==` with a number is false while building, and `when Symbol` matches it.
      State = Data.define(:handle)

      # A value the game works out as it plays: a number, a test or a state (DSL::Value,
      # DSL::Condition, State).
      def self.played?(value) = value.is_a?(DSL::Value) || value.is_a?(DSL::Condition) || value.is_a?(State)

      # The kind of +value+ (:number, :fraction, :flag or :state), or nil for a value no place
      # holds yet. A fraction is a kind of its own: a place holding whole numbers cannot hold one.
      def self.of(value)
        case value
        when DSL::Condition, true, false then :flag
        when DSL::Value
          if value.boolean? then :flag
          elsif value.fraction? then :fraction
          else :number
          end
        when Integer then :number
        when Float then :fraction
        when Symbol, State then :state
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
            when Symbol, State then state_variable(builder, name, 0, place)
            else builder.var(builder.reserve_free_variable_name(name), value)
            end
          new(builder, handle, kind).tap { |made| made.write(value, place) }
        end

        # The variable a place of setup holding +start+ is, starting from +start+ at power-on: the
        # variable itself where +start+ is a `var` handle.
        def self.started(builder, name, start, place)
          return new(builder, start, Kinds.of(start)) if start.is_a?(DSL::Value) && start.handle?

          kind = Kinds.of(start) or refuse_unknown_kind!(start, place)
          return new(builder, state_variable(builder, name, builder.state_number(start, place), place), kind) if kind == :state

          new(builder, builder.var(builder.reserve_free_variable_name(name), start), kind)
        end

        # A variable for a state, kept in a byte: it holds the number of a name, never more than
        # MOST_STATE_NAMES of them.
        def self.state_variable(builder, name, start, _place)
          builder.var(builder.reserve_free_variable_name(name), start, width: :byte)
        end

        # What a read of the place gives: a number's handle, a flag's test, a state's State.
        def read
          case @kind
          when :flag then DSL::Condition.new(@builder, IR::Build.binop(:!=, @handle.node, IR::Build.int(0)))
          when :state then State.new(handle: @handle)
          else @handle
          end
        end

        # +value+ written into the place, refused where it is of another kind.
        def write(value, place)
          refuse_other_kind!(value, place) unless Kinds.of(value) == @kind
          case value
          when DSL::Condition
            @builder.consume_condition(value)
            @builder.store!(@handle.name, value.node)
          when true, false then @handle.store!(value ? 1 : 0)
          when Symbol then @handle.store!(@builder.state_number(value, place))
          when State then @handle.store!(value.handle)
          else @handle.store!(value)
          end
          self
        end

        def increase!(amount) = @handle.increase!(amount)
        def decrease!(amount) = @handle.decrease!(amount)

        def self.refuse_unknown_kind!(value, place)
          shown = class_written(value).name.to_s
          article = shown.match?(/\A[AEIOU]/) ? "an" : "a"
          raise Refused.not_built_yet(place, "A place that holds #{article} #{shown} and that the game changes")
        end

        # The class of +value+ as the game wrote it: an Array or a Range holding values the game
        # works out, and a number or a Symbol the game works out, are the compiler's own while it
        # walks, never the class a refusal names.
        def self.class_written(value)
          case value
          when Walk::PlayedArray then Array
          when Walk::PlayedRange then Range
          when DSL::Value then value.fraction? ? Float : Integer
          when State then Symbol
          else value.class
          end
        end

        private

        # How a refusal names each kind of value.
        KIND_WORDS = { number: "whole numbers", fraction: "a fraction", flag: "true or false", state: "a Symbol" }.freeze

        def refuse_other_kind!(value, place)
          given = KIND_WORDS.fetch(Kinds.of(value), "a #{value.class}")
          raise Refused.not_built_yet(place, "A place that holds #{KIND_WORDS.fetch(@kind)}, then is given #{given} (another kind),")
        end
      end
    end
  end
end
