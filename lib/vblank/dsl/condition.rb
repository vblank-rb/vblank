# frozen_string_literal: true

module VBlank
  module DSL
    # A test the game asks as it plays
    #
    # Comparing two numbers the game keeps (`hp < 1`, `x >= 200`) gives a test, answered yes or
    # no each time the game reaches it. A game asks one with `if`, `unless`, `while` or `until`,
    # and joins two with `&&`, `||` and `!`, as in any Ruby program.
    #
    # ```ruby
    # if hp < 1 && lives > 0
    #   lives -= 1
    # end
    # ```
    #
    # Two tests can also be joined with `&` (both), `|` (either) and `^` (one but not the
    # other), each side in parentheses.
    #--
    # A game branches on one with `if` and joins two with `&&` and `||`.
    # Ruby lets nobody change what those mean, so the compiler turns them into the calls
    # below: #open_branch for `if`, and & (both) and | (either) to combine tests.
    #
    # Code that the compiler does not read must call those itself. There, a native `if
    # (x > 5)` looks right, but a Condition is *truthy* to Ruby, so its body would emit
    # unconditionally at build time with the comparison silently ignored — no error,
    # just a ROM that always runs the branch.
    #++
    class Condition
      Build = IR::Build

      def initialize(builder, node)
        @builder = builder
        @node = node
        @source = self.class.author_source
        @library_verb = self.class.library_game_verb(builder)
        # Enter the builder's "pending" set on birth; a branch or & / | take us back out
        # once we're used. Whatever never leaves was built and never branched on —
        # the fingerprint of a comparison dropped into a native `if`.
        builder.track_condition(self)
      end

      # The IR value node for the test (a comparison binop).
      attr_reader :node # :nodoc:

      # Refuses a test the game works out where +option+ of +verb+ takes true or false: Ruby
      # takes the test itself for true, so the line would do the same whatever the game found.
      def self.refuse_as_option!(verb, option, given) # :nodoc:
        return unless given.is_a?(Condition)

        raise ArgumentError, "`#{verb}` takes `#{option}:` as true or false, written in the game. You gave a " \
                             "test the game works out. To fix this, write true or false."
      end

      # The number question this test answers where Ruby's hands back a number, not true or
      # false (`:nonzero?`), so that a line using it as a number can be refused. Nil otherwise.
      attr_accessor :number_question # :nodoc:

      # Where the author built this Condition ("file.rb:line"), or nil if it can't be
      # pinned down — used to point the orphaned-Condition diagnostic at their code.
      attr_reader :source # :nodoc:

      # The verb of a library file written as game code (RubyCompiler::LIBRARY_GAME_FILES)
      # that made this test while running as plain Ruby in a game the compiler does not
      # build, or nil. Ruby takes such a test as true in the `if` that holds it
      # (Builder#refuse_library_tests_taken_as_true!).
      attr_reader :library_verb # :nodoc:

      # Plain words, for a message: Ruby's own would print the whole build this test belongs to,
      # which on a large game takes minutes.
      def inspect = "a test the game makes as it plays" # :nodoc:

      # A test that holds when both tests hold.
      #
      # Put each side in parentheses, because `&` is worked out before the comparisons are:
      #
      # ```ruby
      # score += 1 if (x > 10) & (y < 50)
      # ```
      def &(other)
        compose(:and, other)
      end

      # A test that holds when either test holds, or both.
      #
      # ```ruby
      # speed = -speed if (x < 0) | (x > 239)
      # ```
      def |(other)
        compose(:or, other)
      end

      # A test that holds when one test holds and the other does not.
      #
      # ```ruby
      # flash += 1 if (a > b) ^ (c < d)
      # ```
      def ^(other)
        compose(:!=, other)
      end

      def when_true(*) # :nodoc:
        raise DSL::Refused, ChangingWord.old_verb_refusal(:when_true, at: Messages::AuthorSource.at_author_line)
      end

      # Every Ruby object has `then`, which would run the block while the game is built and
      # record its body with no test around it. A test is branched on with `if`.
      def then(*, &) # :nodoc:
        raise ArgumentError, "`.then` does not branch on a test. To fix this, write `if`: `if x > 5 ... end`." \
                             "#{" (at #{@source})" if @source}"
      end

      # The library's own branch on a test, for code recording statements by hand. Records an
      # `if` node carrying the block and returns a {Branch} for the other side.
      def record_branch(&block) # :nodoc:
        @builder.consume_condition(self)
        Branch.new(@builder, @builder.record_conditional(@node, &block))
      end

      # The same branch taken a step at a time, for normal Ruby's `if`, whose
      # sides are not blocks. Statements recorded until #close_branch go in it.
      def open_branch # :nodoc:
        @builder.consume_condition(self)
        @builder.open_branch(@node)
      end

      # The other side of the branch #open_branch opened, given the node it gave back.
      def open_other_branch(if_node) = @builder.open_other_branch(if_node) # :nodoc:

      def close_branch = @builder.close_branch # :nodoc:

      # Forget a branch that turned out to hold nothing.
      def take_back_branch(if_node) = @builder.take_back_branch(if_node) # :nodoc:

      # A loop on this test, stopping once it holds, taken a step at a time as a branch is.
      # +test_statements+ are what working the test out recorded (Builder#open_repeat).
      def open_repeat(most_passes, test_statements: []) # :nodoc:
        @builder.consume_condition(self)
        @builder.open_repeat(most_passes, @node, test_statements: test_statements)
      end

      def close_repeat = @builder.close_repeat # :nodoc:

      def hidden_variable(why, like: nil) = @builder.hidden_variable(why, like: like) # :nodoc:

      # The opposite test: it holds when this one does not.
      #
      # ```ruby
      # gravity += 1 if !(y >= FLOOR)
      # ```
      #--
      # A Ruby `!` on a Condition would otherwise answer plain false, and the comparison would be
      # lost with no word said.
      #++
      def !
        @builder.consume_condition(self)
        Condition.new(@builder, Build.binop(:==, @node, Build.int(0)))
      end

      # This test is not needed after all: a plain value beside it decided the answer
      #. Marks it used, and answers false.
      def discard! # :nodoc:
        @builder.consume_condition(self)
        false
      end

      private

      # Build a combined Condition. Both sides must be Conditions — you compose
      # yes/no tests, not raw numbers (a bare number has no branch meaning here).
      # Both operands are folded into the new one, so both are now used.
      def compose(op, other)
        unless other.is_a?(Condition)
          raise ArgumentError,
                "compose conditions with & and |, e.g. (a > b) & (c < d) — got #{other.class}"
        end

        @builder.consume_condition(self)
        @builder.consume_condition(other)
        Condition.new(@builder, Build.binop(op, @node, other.node))
      end

      # The name of the verb the game called, when a method of a library file written as
      # game code is making a test in a build that is not on the compiler; nil otherwise.
      # Only the nearest frames are looked at, so a game of many tests pays little.
      def self.library_game_verb(builder) # :nodoc:
        return if RubyCompiler.compiling?(builder)

        frames = caller_locations(2, 40)
        inside = frames.index { |frame| RubyCompiler.library_game_line?(frame.path, frame.lineno) }
        return unless inside

        outermost = inside
        outermost += 1 while frames[outermost + 1]&.path&.start_with?(Messages::AuthorSource::LIB_DIR)
        frames[outermost].base_label
      end

      # The first call-stack frame outside the library — the author's line — as
      # "path:line", or nil if every frame is internal.
      def self.author_source = Messages::AuthorSource.author_source # :nodoc:
    end
  end
end
