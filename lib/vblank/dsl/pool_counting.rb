# frozen_string_literal: true

module VBlank
  module DSL
    # Counting the things in a pool
    #
    # A pool answers `count`: how many of its things are live, or how many of them a block is
    # true of.
    #--
    # Mixed into Pool. It is its own file, not pool.rb, because pool.rb is read as game code by
    # the plain Ruby compiler, where the count a block asks for would not be built: this one runs
    # as Ruby, handed the game's block walked.
    #++
    module PoolCounting
      # How many things are live right now, as a Value.
      #
      # Given a block, how many live things the block is true of, as Ruby's `count` counts. The
      # block is handed each live thing, as `each` hands it.
      #
      # ```ruby
      # draw_number bullets.count, 8, 8, :white
      # draw_number bullets.count { |b| b.y < 80 }, 8, 24, :white
      # ```
      def count(*given, &block)
        refuse_count_argument!(given) unless given.empty?
        return Value.new(@builder, IR::Build.var_ref(count_var)) unless block

        RubyCompiler.refuse_game_block!(@builder, :count, block)
        counted = @builder.hidden_variable(:counted)
        counted.write_value(0)
        each { |thing| increase_when_true(counted, block.call(thing)) }
        counted
      end

      private

      def refuse_count_argument!(given)
        raise ArgumentError, "`count` of pool :#{@name} was given #{given.map(&:inspect).join(', ')}. " \
                             "A pool's `count` takes no value. To fix this, write `count`, or " \
                             "`count { |thing| test }` to count the things the test holds for."
      end

      # Adds one to +counted+ where +verdict+, what the counting block gave, is true: a test the
      # game works out is a branch, anything else is Ruby's own truth.
      def increase_when_true(counted, verdict)
        if verdict.is_a?(Condition)
          verdict.open_branch
          counted.write_increase(1)
          @builder.close_branch
        elsif verdict
          counted.write_increase(1)
        end
      end
    end
  end
end
