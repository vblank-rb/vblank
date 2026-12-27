# frozen_string_literal: true

module VBlank
  module IR
    # Which values change nothing by being worked out. `and` and `or` work both sides out, always, in
    # the interpreter. A console skips the right side when the left has decided, and that is the
    # same thing only where nobody could tell. A list read past its end stops the game, so it counts
    # as a change. A chance's number was drawn before the test, so asking it changes nothing.
    module Unchanging
      PARTS = Ractor.make_shareable(
        { int: [], var_ref: [], list_len: [], held: [], pressed: [], pulled: [], players_connected: [], local_player: [],
          neg: [:operand], bit_not: [:operand], absolute: [:operand], shift_right: [:operand],
          clamped: %i[operand min max], chance: [:draw], table_get: [:index],
          binop: %i[lhs rhs], mul_fix: %i[lhs rhs], div_fix: %i[lhs rhs] }
      )

      # Whether working +node+ out changes nothing. The block returns whether a part is a number the
      # lowering already knows.
      def self.value?(node, &known)
        return true if known&.call(node)

        parts = PARTS[node.kind]
        !parts.nil? && parts.all? { |part| value?(node.operand_named(part), &known) }
      end

      # Whether the right side of +join+, an `and` or `or`, may go unread when the left side has
      # decided the answer: what changes nothing (#value?), and, where the join says its reads
      # lie inside their lists (Nodes::Binop, set by the plain Ruby compiler alone), a list's item
      # read at an index that changes nothing. A join written in the DSL or built by hand keeps the
      # old rule: an index out of range on its right side stops the game, as the interpreter's
      # does. The block answers true for a part the lowering knows to be a number.
      def self.right_side_skippable?(join, &known)
        value?(join.rhs) do |part|
          known&.call(part) ||
            (join.reads_inside && part.is_a?(Node) && part.kind == :list_get && value?(part.index, &known))
        end
      end

      # The kinds of working-out whose number depends on the variables it reads and on nothing
      # else: no button, no list, no clock, which change without a statement naming them.
      READ_ONLY_VARIABLES = %i[int var_ref binop neg bit_not absolute shift_right clamped table_get mul_fix div_fix].freeze

      # The statements that change one variable, and the operand naming it. A `repeat` changes its
      # own index, and its lines are proven one by one as the walk reaches them.
      VARIABLE_WRITERS = Ractor.make_shareable({ set: :var, add: :var, sub: :var, negate: :var, abs: :var,
                                                 negate_abs: :var, clamp: :var, copy: :dest, repeat: :index })

      # The statements that only draw, changing no variable, list or anything a working-out reads. A
      # background's cell is part of the picture: no working-out reads one.
      ONLY_DRAWING = %i[pixel fill_rect draw_rect_at blit blit_pose draw_text draw_digit clear_screen
                        draw_column_at fill_face set_tile].freeze

      # What a line that makes a sprite or a background adds to the program beside the variables it
      # sets. None changes a variable. They are not among the lines .leaves_variables? passes, since
      # such a line also starts the thing's variables at power-on, from the numbers it is handed: a
      # copy of one of those is needed there, past what the statements around it show.
      PLACING = %i[object backing_buffer bitmap table background place_bar].freeze

      # The statements that change one item of a list, and no variable: a list is no variable, and
      # an item past its end stops the game.
      LIST_ITEM_WRITES = %i[list_set].freeze

      # The statements that put an item at the end of a list, changing its length and no variable. Not
      # among the lines .leaves_variables? passes, whose callers also ask that no list's length changes.
      LIST_GROWERS = %i[list_push].freeze

      # A test changes what its sides change, and nothing more.
      TESTS = %i[if else].freeze

      # The statements that end the game: nothing after one reads a variable again.
      ENDS_THE_GAME = %i[stop].freeze

      # The jumps out of a loop's turn: they go to another statement and change no variable.
      LOOP_JUMPS = %i[break_repeat next_repeat].freeze

      # Does +statement+, and everything it holds, leave every variable in +read+ alone? Yes only
      # with a proof: each node is a working-out, a test, a draw, or a change to a variable not in
      # +read+. Anything else counts as a change (a call can change anything, a wait lets the
      # frame's timers run), so a missed proof keeps a copy, never gives a wrong number.
      def self.left_alone_by?(statement, read) = statement.walk.all? { |node| leaves_variables?(node, read) }

      # The variables +node+ reads, or nil where it reads anything else.
      def self.variables_read(node) = reads(node) { false }&.variables

      # What a working-out reads: the variables, and the lists, by name.
      Reads = Data.define(:variables, :lists)

      # The Reads of +node+, or nil where it reads anything but variables and the lists the block
      # answers true for, by name, their items or their lengths: those never read past their end,
      # which would stop the game.
      def self.reads(node)
        variables = []
        lists = []
        node.walk do |each_node|
          if %i[list_get list_len].include?(each_node.kind) && yield(each_node.name)
            lists << each_node.name
            next
          end
          return nil unless READ_ONLY_VARIABLES.include?(each_node.kind)

          variables << each_node.name if each_node.kind == :var_ref
        end
        Reads.new(variables: variables, lists: lists)
      end

      # Does +statement+, and everything it holds, leave what +reads+ (Reads) names alone? Yes only
      # with a proof, as in .left_alone_by?: a list is left alone by a change to an item of another, or by an item put
      # at the end of another. A caller that asks only whether a value may have changed, and leaves
      # out no copy, passes the lines that place a sprite or a background too (+placing+).
      def self.reads_left_alone_by?(statement, reads, placing: false)
        statement.walk.all? do |node|
          next true if placing && PLACING.include?(node.kind)
          next !reads.lists.include?(node.name) if LIST_GROWERS.include?(node.kind)

          leaves_variables?(node, reads.variables) && !(LIST_ITEM_WRITES.include?(node.kind) && reads.lists.include?(node.name))
        end
      end

      # Does +node+, met inside a statement, leave every variable in +read+ alone?
      def self.leaves_variables?(node, read)
        return true if node.value? || ONLY_DRAWING.include?(node.kind) || TESTS.include?(node.kind) || ENDS_THE_GAME.include?(node.kind) ||
                       LIST_ITEM_WRITES.include?(node.kind) || LOOP_JUMPS.include?(node.kind)

        operand = VARIABLE_WRITERS[node.kind]
        !operand.nil? && !read.include?(node.operand_named(operand))
      end
    end
  end
end
