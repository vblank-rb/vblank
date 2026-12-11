# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # The walks of an Array that answer one value, `find`, `any?`, `all?`, `count`, `sum`, `min` and `max`, written out as the
    # `each` a person would write in their place, so the walk builds them as it builds any `each`:
    #
    #     glyph = GLYPHS.find { |glyph| glyph.name == name }
    #
    # is walked as
    #
    #     found = nil
    #     GLYPHS.each { |glyph| if (glyph.name == name) then found = glyph; break end }
    #     glyph = found
    #
    # An Array of numbers, Symbols or flags leaves its walk with `break`, as a hand-written walk would. The console walks
    # an Array of objects only as rounds written out one after another, which a `break` under a test the game works out
    # cannot leave; so a walk of objects keeps a flag that says it is done instead, and asks the block nothing once it is set:
    #
    #     GLYPHS.each { |glyph| if !done && (glyph.name == name) then found = glyph; done = true end }
    #
    # Either way the block runs on the same items, in the same order, as many times as Ruby runs it: Array#find stops at
    # the first item it answers true for, `any?` likewise, `all?` at the first false, and `count` and `sum` run it on every
    # item. `min` and `max` hand it two items, the next one and the best so far, from the second item on, and keep the
    # next one where it answers below 0 (`min`) or above 0 (`max`), as `rb_ary_min` and `rb_ary_max` do.
    #
    # The block's own names and body go in the `each` written out, its body in the test, so a local it reads is the same
    # number of scopes out as where the game wrote it. The locals the written lines keep their answer in are named for
    # where the call is in the file, so no two walks share one, and start with `__`, which no game writes. Every node
    # written stands where the call stands in the game's file, so an error names that line; a call is written out once per
    # Ractor and kept, as the game's own tree is (Source), so every build of the game walks the same nodes.
    #
    # ### What stays refused
    #
    # A block that changes the game where it is written: a local outside it, a field, an item of an Array, read from its tree;
    # and an Array's size or items changed by a call, which the walk refuses where it meets the call on an Array
    # (ArrayCalls#refuse_change_in_walk!), since `<<` or `pop` by name may be a number's shift or a method of the game's.
    # These walks ask a question of an Array, and a change belongs in an `each`. A method the block calls runs as Ruby runs
    # it, as many times as Ruby calls it. `next`, `break` and `return` out of the block are refused too: each would leave
    # the `each` written out, not the walk the game wrote.
    module ArrayWalks
      # The walks given a block, and how many values each takes.
      WITH_BLOCK = Ractor.make_shareable({ find: 0..0, detect: 0..0, any?: 0..0, all?: 0..0, none?: 0..0, one?: 0..0, count: 0..0, sum: 0..1,
                                           min: 0..0, max: 0..0, min_by: 0..0, max_by: 0..0, find_index: 0..0, index: 0..0 })

      # The walks given no block that are written out here, and how many values each takes. `sum`, `min` and `max` given
      # nothing are answered by ArrayCalls without a walk, `count` given nothing is the Array's size, and `find` given no
      # block makes an Enumerator.
      WITHOUT_BLOCK = Ractor.make_shareable({ any?: 0..0, all?: 0..0, none?: 0..0, one?: 0..0, count: 1..1, sum: 1..1, find_index: 1..1, index: 1..1 })

      # The walks that make an Enumerator where they are given no block and no value.
      BLOCK_ONLY = %i[find detect min_by max_by find_index index].freeze

      # The walks that hand the block one item and read it.
      FINDS = %i[find detect].freeze

      # The walks that hand the block two items.
      BESTS = %i[min max].freeze

      # The walks that answer the place of an item, which count the rounds as `each_with_index` does.
      INDEXES = %i[find_index index].freeze

      # The walks that keep the item whose block answer is the greatest or the least.
      KEYED_BESTS = %i[min_by max_by].freeze

      # A walk written out: the lines run before the `each`, the `each` itself, and the read of the answer. +given+ names
      # the local that the value the walk was given goes in, before the lines, or is nil.
      Written = Data.define(:starts, :walk, :answer, :given)

      # A part of a block that a walk of these refuses: the node, and the words of the refusal. +changes+ where it changes
      # the game, which is refused by design; a jump out of the block is not built.
      Refusal = Data.define(:node, :what, :changes)

      # Where the block's body goes in a walk written out.
      BODY = :__walk_body

      # The nodes that write a place outside the block wherever they are written in it. A local is outside where it is
      # one the block did not make (LOCAL_WRITES, by depth).
      PLACE_WRITES = [
        Prism::InstanceVariableWriteNode, Prism::InstanceVariableOperatorWriteNode, Prism::InstanceVariableAndWriteNode,
        Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableTargetNode, Prism::ClassVariableWriteNode,
        Prism::ClassVariableOperatorWriteNode, Prism::ClassVariableAndWriteNode, Prism::ClassVariableOrWriteNode,
        Prism::ClassVariableTargetNode, Prism::GlobalVariableWriteNode, Prism::GlobalVariableOperatorWriteNode,
        Prism::GlobalVariableAndWriteNode, Prism::GlobalVariableOrWriteNode, Prism::GlobalVariableTargetNode,
        Prism::IndexOperatorWriteNode, Prism::IndexAndWriteNode, Prism::IndexOrWriteNode, Prism::IndexTargetNode,
        Prism::CallOperatorWriteNode, Prism::CallAndWriteNode, Prism::CallOrWriteNode, Prism::CallTargetNode
      ].freeze

      LOCAL_WRITES = [Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableAndWriteNode,
                      Prism::LocalVariableOrWriteNode, Prism::LocalVariableTargetNode].freeze

      # The nodes that open a scope of locals inside a block, and those a `next` or `break` in leaves instead of the block.
      INNER_SCOPES = [Prism::BlockNode, Prism::LambdaNode].freeze
      INNER_LOOPS = [Prism::WhileNode, Prism::UntilNode, Prism::ForNode, *INNER_SCOPES].freeze

      module_function

      # Is +name+, given +count+ values and a block where +block+, a walk written out here?
      def walk?(name, count, block:)
        counts = (block ? WITH_BLOCK : WITHOUT_BLOCK)[name]
        !counts.nil? && counts.include?(count)
      end

      # The walk +node+ calls, written out, left by +leaves+ (:break or :flag): kept per Ractor by
      # +node+. +as+ is the walk written where it is not the call's own name: `minmax` is a `min`
      # and a `max`, each a walk of its own.
      def written(node, leaves, given:, fraction_key: false, as: node.name)
        kept = Ractor.current[:vblank_ruby_compiler_array_walks] ||= ObjectSpace::WeakMap.new
        (kept[node] ||= {})[[leaves, given, fraction_key, as]] ||= write(node, leaves, given, fraction_key, as)
      end

      # +node+'s walk written out, as text, then parsed, placed where +node+ is, and the game's block put in.
      def write(node, leaves, given, fraction_key, as)
        suffix = "#{node.location.start_offset}_#{node.location.end_offset}#{as == node.name ? '' : "_#{as}"}"
        local = ->(role) { "__walk_#{role}_#{suffix}" }
        text = source(node, local, leaves, given, fraction_key, as)
        # `given = given` first, so Prism reads `given` as a local where the lines name it; it is never walked, since the
        # walk puts the value in the local itself.
        text = "#{local.call(:given)} = #{local.call(:given)}\n#{text}" if given
        lines = Prism.parse(text).value.statements.body.map { |line| HandedBlocks.relocated(line, node.location) }
        lines = lines.drop(1) if given
        *starts, walk, answer = lines
        walk = walk.copy(block: game_block(walk.block, node)) if node.block
        Written.new(starts: starts.freeze, walk: walk, answer: answer, given: given ? local.call(:given) : nil)
      end

      # The text of +node+'s walk, each local named by +local+. +given+ where the call was given a value, which the walk
      # finds in the local `given` names.
      def source(node, local, leaves, given, fraction_key, as)
        answer = local.call(:answer)
        item = item_name(node, local)
        test = node.block ? "(#{BODY})" : item
        lines =
          case node.name
          when :find, :detect then found(answer, local.call(:done), item, leaves)
          when :any? then ["#{answer} = false", "items.each { |#{item}| #{asked(answer, test, leaves, until_true: true)} }"]
          when :all? then ["#{answer} = true", "items.each { |#{item}| #{asked(answer, test, leaves, until_true: false)} }"]
          when :none? then ["#{answer} = true", "items.each { |#{item}| #{none_asked(answer, test, leaves)} }"]
          when :one? then one_of(answer, item, test, leaves)
          when :find_index, :index then found_at(answer, local, item, given ? "(#{item} == #{local.call(:given)})" : test, leaves)
          when :min_by, :max_by then best_by(node, answer, item, local, fraction_key)
          when :count then counted(answer, item, local, test, given)
          when :sum then ["#{answer} = #{given ? local.call(:given) : 0}", "items.each { |#{item}| #{answer} += #{test} }"]
          else best(node, answer, local, as)
          end
        [*lines, node.name == :one? ? "(#{answer} == 1)" : answer].join("\n")
      end

      # A round of `none?`: +answer+ turned false where +test+ answers so, and the walk left, or asked no more.
      def none_asked(answer, test, leaves)
        return "if #{test} then #{answer} = false; break end" if leaves == :break

        "#{answer} = false if #{answer} && #{test}"
      end

      # `one?`: the items +test+ answers true for are counted in +answer+, to a second one, where Ruby's walk stops; the call
      # answers whether that is one.
      def one_of(answer, item, test, leaves)
        asked = leaves == :break ? "if #{test} then #{answer} += 1; break if #{answer} > 1 end" : "#{answer} += 1 if #{answer} < 2 && #{test}"
        ["#{answer} = 0", "items.each { |#{item}| #{asked} }"]
      end

      # `find_index` and `index`: the place of the first item +test+ answers true for, or nil. The walk counts the places
      # itself (`each_with_index`), so a counted loop's own number is the answer.
      def found_at(answer, local, item, test, leaves)
        at = local.call(:at)
        return ["#{answer} = nil", "items.each_with_index { |#{item}, #{at}| if #{test} then #{answer} = #{at}; break end }"] if leaves == :break

        done = local.call(:done)
        ["#{answer} = nil", "#{done} = false", "items.each_with_index { |#{item}, #{at}| if !#{done} && #{test} then #{answer} = #{at}; #{done} = true end }"]
      end

      # `max_by` and `min_by`: the first item whose block answer goes beyond every one before it, as Ruby's walk keeps it
      # (an item whose answer is level with the best does not replace it). The block is asked once for each item.
      def best_by(node, answer, item, local, fraction_key)
        key = local.call(:key)
        seen = local.call(:seen)
        better = node.name == :min_by ? "<" : ">"
        ["#{answer} = nil", "#{key} = #{fraction_key ? '0.0' : '0'}", "#{seen} = false",
         "items.each { |#{item}| #{key}_now = (#{BODY}); if !#{seen} || #{key}_now #{better} #{key} then #{answer} = #{item}; #{key} = #{key}_now; #{seen} = true end }"]
      end

      def found(answer, done, item, leaves)
        test = "(#{BODY})"
        return ["#{answer} = nil", "items.each { |#{item}| if #{test} then #{answer} = #{item}; break end }"] if leaves == :break

        ["#{answer} = nil", "#{done} = false", "items.each { |#{item}| if !#{done} && #{test} then #{answer} = #{item}; #{done} = true end }"]
      end

      # A round of `any?` (+until_true+) or `all?`: +answer+ turned over where +test+ answers so, and the walk left, or asked
      # no more where the walk goes on.
      def asked(answer, test, leaves, until_true:)
        set = until_true ? "true" : "false"
        held = until_true ? test : "!#{test}"
        return "if #{held} then #{answer} = #{set}; break end" if leaves == :break

        "#{answer} = #{set} if #{until_true ? '!' : ''}#{answer} && #{held}"
      end

      # `count` given a block counts where it answers true, and given a value counts the items `==` to it.
      def counted(answer, item, local, test, given)
        test = "(#{item} == #{local.call(:given)})" if given
        ["#{answer} = 0", "items.each { |#{item}| #{answer} += 1 if #{test} }"]
      end

      # `min` or `max` given a block: the first item, then each later one the block answers below 0
      # or above 0 for. Given no block, the item's own
      # `<=>` is asked of it, the next item first and the best so far its argument, as `rb_ary_min`
      # and `rb_ary_max` ask it.
      def best(node, answer, local, as)
        at = local.call(:at)
        way = as == :min ? "<" : ">"
        unless node.block
          one = local.call(:item)
          return ["#{answer} = nil", "items.each_with_index { |#{one}, #{at}| #{answer} = #{one} if #{at} == 0 || (#{one} <=> #{answer}) #{way} 0 }"]
        end

        one, other = node.block.parameters.parameters.requireds.map(&:name)
        ["#{answer} = nil", "items.each_with_index { |#{one}, #{at}| #{answer} = #{one} if #{at} == 0 || (#{other} = #{answer}; (#{BODY})) #{way} 0 }"]
      end

      # The name a round's item is read by: the block's own plain name, `it` or `_1` for `find`, and a name of the walk's
      # own where the block takes none or the walk reads none (#refusal holds the rest).
      def item_name(node, local)
        parameters = node.block&.parameters
        return local.call(:item) unless (FINDS.include?(node.name) || KEYED_BESTS.include?(node.name) || INDEXES.include?(node.name)) && parameters

        case parameters
        when Prism::ItParametersNode then "it"
        when Prism::NumberedParametersNode then "_1"
        else plain_names(parameters).first
        end
      end

      # The block of the `each` written out (+written+), with the game's names and body: its body where BODY stands. Where
      # the walk names the items itself, the written names stay.
      def game_block(written, node)
        block = node.block
        body = swapped(written.body) { |each| each.copy(body: block.body) if placeholder?(each) }
        own_names = BESTS.include?(node.name) || INDEXES.include?(node.name) || block.parameters.nil?
        written.copy(parameters: own_names ? written.parameters : block.parameters, body: body)
      end

      # Is +node+ the `(__walk_body)` the game's body goes in?
      def placeholder?(node)
        return false unless node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.one?

        held = node.body.body.first
        held.is_a?(Prism::CallNode) && held.name == BODY && held.receiver.nil?
      end

      # +node+ with each node under it the block answers a node for swapped for that node.
      def swapped(node, &replacement)
        found = yield(node)
        return found if found

        fields = Prism::Reflection.fields_for(node.class).map(&:name)
        changes = node.deconstruct_keys(nil).slice(*fields).to_h do |key, held|
          if held.is_a?(Prism::Node) then [key, swapped(held, &replacement)]
          elsif held.is_a?(Array) then [key, held.map { |each| each.is_a?(Prism::Node) ? swapped(each, &replacement) : each }]
          else [key, held]
          end
        end
        node.copy(**changes)
      end

      # The plain names +parameters+, a BlockParametersNode, takes, or [] where it takes anything else.
      def plain_names(parameters)
        inner = parameters.parameters
        return [] unless inner && inner.requireds.all?(Prism::RequiredParameterNode) && inner.optionals.empty? && inner.rest.nil? &&
                         inner.posts.empty? && inner.keywords.empty? && inner.keyword_rest.nil? && inner.block.nil?

        inner.requireds.map(&:name)
      end

      # What a walk of these refuses in +node+'s block, or nil: names the walk cannot hand the items to, a jump out of
      # the block, or a change to the game.
      def refusal(node)
        block = node.block
        return nil unless block

        names_refusal(node, block) || body_refusal(node.name, block.body, 0, false)
      end

      def names_refusal(node, block)
        parameters = block.parameters
        fits =
          if BESTS.include?(node.name) then parameters.is_a?(Prism::BlockParametersNode) && plain_names(parameters).size == 2
          elsif INDEXES.include?(node.name) then parameters.is_a?(Prism::BlockParametersNode) && plain_names(parameters).size == 1
          elsif (FINDS + KEYED_BESTS).include?(node.name) && parameters.is_a?(Prism::BlockParametersNode) then plain_names(parameters).size == 1
          elsif (FINDS + KEYED_BESTS).include?(node.name) && parameters.is_a?(Prism::NumberedParametersNode) then parameters.maximum == 1
          else true
          end
        fits ? nil : Refusal.new(node: block, what: "A block that takes `#{parameters&.slice || 'no names'}`, given to `#{node.name}`,", changes: false)
      end

      # The first part of +node+, under the block given to +name+ and +scopes+ scopes inside it, that the walk refuses:
      # +looped+ where a loop or block inside the block holds it, which a `next` or `break` leaves instead.
      def body_refusal(name, node, scopes, looped)
        return nil if node.nil?

        refused = part_refusal(name, node, scopes, looped)
        return refused if refused

        inner = INNER_SCOPES.any? { |kind| node.is_a?(kind) } ? scopes + 1 : scopes
        inside_loop = looped || INNER_LOOPS.any? { |kind| node.is_a?(kind) }
        node.compact_child_nodes.each do |child|
          found = body_refusal(name, child, inner, inside_loop)
          return found if found
        end
        nil
      end

      def part_refusal(name, node, scopes, looped)
        jump = case node
               when Prism::ReturnNode then "return"
               when Prism::NextNode then "next" unless looped
               when Prism::BreakNode then "break" unless looped
               end
        return Refusal.new(node: node, what: "`#{jump}` in a block given to `#{name}`", changes: false) if jump

        Refusal.new(node: node, what: "A block given to `#{name}` that changes the game", changes: true) if changes?(node, scopes)
      end

      # Does +node+, +scopes+ scopes inside a block, change something outside it?
      def changes?(node, scopes)
        return true if PLACE_WRITES.any? { |kind| node.is_a?(kind) }
        return node.depth > scopes if LOCAL_WRITES.any? { |kind| node.is_a?(kind) }
        return false unless node.is_a?(Prism::CallNode)

        node.attribute_write?
      end
    end
  end
end
