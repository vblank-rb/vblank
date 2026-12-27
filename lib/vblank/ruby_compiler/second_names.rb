# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A second name given a Hash that a literal in a loop makes (`prev = cur`), mixed into Walk.
    # Ruby makes a new Hash each round, and the second name keeps the old one. VBlank keeps one
    # Hash for the line, so the name is refused where a line can read it after the literal has run
    # again (LoopRounds says which literals ran in the round).
    #
    # Method: our own. A reaching-definitions flow analysis would be exact; ours reads the text of
    # the loop in round order, which can refuse a name that no run reads stale.
    module SecondNames
      # +name+ and the line +write+ that gave it the Hash of +value+, a line that names another, with
      # +root+, the block or method body the line is written in, in +file+. +field+ for an instance
      # variable or a field of an object, which outlives any round.
      SecondName = Data.define(:write, :value, :name, :field, :place, :root, :file)

      private

      # +given+ written by +write+ into the name +name+: noted where it may be a Hash of a loop and
      # +write+ takes it from another name.
      def note_second_name(write, name, given, field:)
        rounds = @builder.choices.loop_rounds
        return unless rounds.open? && !library_walk?

        values = values_written(@found.node, write)
        value = values.find { |each| names_another?(each, name) || dup?(each) } or return
        choice = choice_of(given)
        held = (choice ? choice.members.filter_map(&:object) : [given]).grep(Hash)
        # A `dup` is a Hash of its own, and the Hashes it holds are the ones the first one holds.
        held = held.flat_map { |hash| nested_hashes(hash) } if dup?(value)
        sites = held.filter_map { |hash| @builder.hash_made_site(hash) }
        return if sites.empty?

        second = SecondName.new(write:, value:, name:, field:, place: place(write), root: @found.node, file: @found.file)
        rounds.note_second_name(second, sites)
      end

      # The values the line +write+ under +root+ may give its name, seen through parentheses, a test
      # with its sides and `||`. Empty for a line whose value is not written beside the name (a
      # `for`'s name).
      def values_written(root, write)
        case write
        when Prism::CallNode then plain_values(write.arguments&.arguments&.last)
        when Prism::LocalVariableTargetNode, Prism::InstanceVariableTargetNode then plain_values(split_value(root, write))
        else write.respond_to?(:value) ? plain_values(write.value) : []
        end
      end

      def split_value(root, target)
        multi = prism_path(root, target)&.[](-2)
        return unless multi.is_a?(Prism::MultiWriteNode) && multi.value.is_a?(Prism::ArrayNode)

        at = multi.lefts.index { |each| each.equal?(target) }
        at && multi.value.elements[at]
      end

      def plain_values(node)
        case node
        when nil then []
        when Prism::ParenthesesNode then plain_values(node.body)
        when Prism::StatementsNode then plain_values(node.body.last)
        when Prism::ElseNode then plain_values(node.statements)
        when Prism::IfNode then [*plain_values(node.statements), *plain_values(node.subsequent)]
        when Prism::UnlessNode then [*plain_values(node.statements), *plain_values(node.else_clause)]
        when Prism::AndNode, Prism::OrNode then [*plain_values(node.left), *plain_values(node.right)]
        else [node]
        end
      end

      # Is +value+ a read of a name other than +name+: a local, an instance variable or a reader?
      def names_another?(value, name)
        case value
        when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode then value.name != name
        when Prism::CallNode then !value.receiver.nil? && value.arguments.nil? && value.block.nil? && !dup?(value)
        else false
        end
      end

      def dup?(value) = value.is_a?(Prism::CallNode) && value.name == :dup && !value.receiver.nil? && value.arguments.nil?

      def nested_hashes(hash) = hash.values.grep(Hash).flat_map { |each| [each, *nested_hashes(each)] }

      # +second+, whose literal known by +site+ ran in the round ending.
      def refuse_stale_second_name!(second, site)
        return unless second.field || read_after_made?(second, site)

        raise Refused.at(second.place, "A second name, `#{second.name}`, for a Hash that a loop makes again",
                         why: "The line at #{site[2]} makes this Hash again each round. Ruby makes a new one, so `#{second.name}` " \
                              "keeps the old one. VBlank keeps one Hash for the line, so `#{second.name}` would read the new numbers.",
                         fix: "To fix this, copy the numbers you want into variables of their own, as " \
                              "`#{second.name.to_s.delete_prefix('@')}_x = #{second.value.slice}[:x]` for the key `:x`.")
      end

      # May a line read the local of +second+ after the Hash its literal at +site+ makes is made
      # again? A local of a block that is a loop ends with its round, and any other name goes round
      # the outermost loop. A read is stale where the literal can run after the name is given its
      # Hash and no line between gives the name another.
      def read_after_made?(second, site)
        path = prism_path(second.root, second.write) or return false
        loops = path.drop(1).select { |each| round_node?(each) }
        own = loops.reverse.find { |each| each.is_a?(Prism::CallNode) && each.block.locals.include?(second.name) }
        scope = own || loops.first or return false

        made = offset_made(second, site, scope)
        # `prev, cur = cur, { a: m }` makes the Hash after `prev` is given the one before.
        kills = killing_lines(scope, second.name).reject { |line, *| makes_own?(second, line, made) }
        given = position_given(second.root, second.write)
        name_reads(own || second.root, second.name).any? do |read|
          at = read.location.start_offset
          if at >= scope.location.end_offset
            kills.none? { |_, at_end, branch| branch.nil? && at_end > made }
          elsif at < scope.location.start_offset
            false
          elsif own
            given <= made && made < at && kills.none? { |line, at_end, branch| runs_between?(made, at_end, at, false) && gives_before?(branch, read, line, at_end) }
          else
            kills.none? { |line, at_end, branch| runs_between?(made, at_end, at, true) && gives_before?(branch, read, line, at_end) }
          end
        end
      end

      def makes_own?(second, line, made) = line.equal?(second.write) && holds_offset?(write_statement(second.root, line), made)

      # Does the line +line+, under the test side +branch+ and ending at +at_end+, give its name on
      # every way to +read+?
      def gives_before?(branch, read, line, at_end)
        branch.nil? || (at_end <= read.location.start_offset && (branch.equal?(line) || holds_node?(branch, read)))
      end

      # Is a line that ends at +at_end+ run after +made+ and before +at+? +round+ where the lines go
      # round again, so the run from +made+ may come back to the top.
      def runs_between?(made, at_end, at, round)
        return made < at_end && at_end <= at if made < at

        round && (at_end > made || at_end <= at)
      end

      # Each line of +scope+ that gives +name+ a value, other than one that may leave it as it was,
      # as the line, where its statement ends and the test side it is under, or nil. The values of a
      # line are all read before it ends.
      def killing_lines(scope, name)
        name_gives(scope, name).filter_map do |line|
          next if values_written(scope, line).any? { |value| value.is_a?(Prism::LocalVariableReadNode) && value.name == name }

          [line, write_statement(scope, line).location.end_offset, side_holding(prism_path(scope, line), line)]
        end
      end

      # Where the value of +line+ is taken: at its end, or before its first value where it gives
      # several names, whose values are all worked out before any name is given.
      def position_given(root, line)
        return line.location.end_offset unless line.is_a?(Prism::LocalVariableTargetNode)

        write_statement(root, line).location.start_offset
      end

      # The statement of +line+, a write or one name of a line that gives several.
      def write_statement(root, line) = line.is_a?(Prism::LocalVariableTargetNode) ? prism_path(root, line)[-2] : line

      # Where the literal known by +site+ runs, as an offset in the loop +scope+: its own, or that
      # of the call from there that reaches it, or the start of the loop where neither is in it.
      def offset_made(second, site, scope)
        written = site[1].last
        return written if site[2].start_with?("#{File.basename(second.file)}:") && holds_offset?(scope, written)

        site.last.grep(Integer).find { |each| holds_offset?(scope, each) } || scope.location.start_offset
      end

      def holds_offset?(node, offset) = offset >= node.location.start_offset && offset < node.location.end_offset

      # The innermost side of a test holding +write+, at the end of +path+ from the loop, or nil
      # where the loop runs it on every round. An inner loop may run no rounds, and a jump above
      # the line may leave it, so either makes a side of its own.
      def side_holding(path, write)
        return write if [Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode].any? { |kind| write.is_a?(kind) }
        return write if jumps_before?(path.first, write.location.start_offset)

        path.each_cons(2).reverse_each do |parent, child|
          next if parent.equal?(path.first)
          return child if round_node?(parent) ||
                          [Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::RescueNode].any? { |kind| parent.is_a?(kind) } ||
                          ([Prism::AndNode, Prism::OrNode].any? { |kind| parent.is_a?(kind) } && child.equal?(parent.right))
        end
        nil
      end

      def jumps_before?(node, before)
        return false if node.location.start_offset >= before

        [Prism::NextNode, Prism::BreakNode, Prism::ReturnNode].any? { |kind| node.is_a?(kind) } ||
          node.compact_child_nodes.any? { |child| jumps_before?(child, before) }
      end

      def round_node?(node)
        [Prism::WhileNode, Prism::UntilNode, Prism::ForNode].any? { |kind| node.is_a?(kind) } ||
          (node.is_a?(Prism::CallNode) && node.name != :game_loop && node.block.is_a?(Prism::BlockNode))
      end

      # The nodes from +node+ down to +target+, or nil where it is not under it.
      def prism_path(node, target)
        return [node] if node.equal?(target)

        node.compact_child_nodes.each do |child|
          path = prism_path(child, target)
          return [node, *path] if path
        end
        nil
      end

      def holds_node?(node, inner) = !prism_path(node, inner).nil?

      def name_reads(node, name, found = [])
        found << node if Walk::LOCAL_READS.any? { |kind| node.is_a?(kind) } && node.name == name
        node.compact_child_nodes.each { |child| name_reads(child, name, found) }
        found
      end

      def name_gives(node, name, found = [])
        found << node if [Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode].any? { |kind| node.is_a?(kind) } && node.name == name
        node.compact_child_nodes.each { |child| name_gives(child, name, found) }
        found
      end
    end
  end
end
