# frozen_string_literal: true

module VBlank
  module RubyCompiler
    module Kinds
      # A value the game works out that is true or false at one moment and a whole number at
      # another, and nil where the place may hold it too (NIL): a place read that was given both
      # (`alive = true`, then `alive = hp`).
      #
      # ### What the console keeps
      #
      # Two variables: the number (a flag is 0 or 1 there) and a byte beside it that says which kind
      # the place holds now, FLAG or NUMBER. This is a pick over two known kinds, as a Choice is a
      # pick over known objects: a read that depends on the kind is walked once for each, each on
      # its own side of a branch on the byte (MixedCalls). A flag has no `+`, so that side stops the
      # game in Ruby's words.
      #
      # Not a Data: two are compared only by which object they are, as OrNil is.
      class Mixed
        # What the kind byte holds where the place holds true or false.
        FLAG = 0

        # What the kind byte holds where the place holds a whole number.
        NUMBER = 1

        # What the kind byte holds where the place holds nil, in a place that may.
        NIL = 2

        attr_reader :handle, :tag

        # +nilable+ where the place may hold nil too: its handle is 0 then, and its byte NIL.
        def initialize(builder, handle, tag, nilable: false)
          @builder = builder
          @handle = handle
          @tag = tag
          @nilable = nilable
        end

        def nilable? = @nilable

        # The same place read where it is known not to be nil.
        def without_nil = Mixed.new(@builder, @handle, @tag)

        # A test of whether the place holds nil now.
        def nil_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(NIL)))

        # A test of whether the place holds a whole number now.
        def number_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(NUMBER)))

        # The number it holds, where it holds one. Read from the variable's node, not as the
        # variable: one that was first given true or false is a flag to every test the walk makes of
        # a variable's name, and a number beside true is false of it.
        def number = DSL::Value.new(@builder, @handle.node)

        # The true or false it holds, where it holds one.
        def flag = DSL::Condition.new(@builder, IR::Build.binop(:!=, @handle.node, IR::Build.int(0)))

        # Ruby's truth of it: a number is true whatever it is, so only a flag may be false.
        def truth = number_test | flag

        # The nodes of the IR that reading it reads.
        def nodes = [@handle.node, @tag.node]
      end
    end
  end
end
