# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # `case value in pattern ... end`, mixed into Walk: each `in` of a case is a test of the value
    # that the walk works out from what it knows, and the names it binds are set on the side it
    # takes.
    #
    # ### What a pattern is
    #
    # - a name (`in n`), which matches anything and holds it;
    # - a value or a class, a range or `nil` (`in 0`, `in Integer`, `in 2..4`), tested as a `when` is;
    # - `pattern => name`, which holds what the pattern matched;
    # - `a | b`, either of two patterns that bind no name;
    # - `[first, *]`, `[a, b]` or `Point[a, b]`, which asks an Array, or a Struct's members in order,
    #   for its items;
    # - `{ x: }`, `{ x: Integer => n }` or `Point(x:)`, which asks a Struct for the members it names;
    # - `[*, 3, *]`, a find pattern: each place the written items can start in the Array, in turn,
    #   and a name inside it holds what the first place that matches gave it;
    # - `[first, *rest]`, a name for the items the pattern leaves over, as an Array;
    # - `^n` and `^(n + 1)`, a value the game holds or works out, tested as a `when` is;
    # - `{ x:, **rest }`, the Struct members not named, as a Hash that keeps the numbers the game
    #   works out as they were, and `**nil`, no member besides those named.
    #
    # An `in` may have a guard, `in n if n > 1` or `in n unless n > 1`. A pattern the walk cannot
    # take apart is refused naming the line. A find pattern that names the items before or after
    # it, on an Array holding more items than it asks for, is refused: those Arrays differ in size.
    #
    # ### What the walk knows
    #
    # An Array or a Struct is taken apart into the items it holds as the walk reaches the line, as
    # `deconstruct` gives them. Its size is known, so `[a, b]` against three items is no match, and
    # a Struct has the members its class names, so `{ z: }` against a Struct with none is no match.
    # What the game works out is the number a member holds, so a test of it is a test of the game's
    # (a Condition), and the first `in` whose test holds is the one that runs.
    #
    # A case with no `else` that matches nothing stops the game with Ruby's NoMatchingPatternError.
    module Patterns
      private

      # `case value in ...` at +node+, +wanted+ where its answer is used.
      def case_match_of(node, wanted:)
        refuse_not_built!(node, "`case` with no value to match") unless node.predicate

        subject = settled_unless_live(taken(value(node.predicate)), node.predicate, true)
        # An `in nil` handles a read that gives nil wherever it stands, as a `when nil` does
        # (Branches#note_nil_clause).
        note_nil_asked(subject) if node.conditions.any? { |clause| names_nil?(clause.pattern) }
        in_clauses(node, node.conditions, subject, node.else_clause, wanted)
      end

      # The `in`s of +clauses+ in turn, then +otherwise+, or a stop of the game where there is none.
      def in_clauses(node, clauses, subject, otherwise, wanted)
        if clauses.empty?
          return side(otherwise, wanted) if otherwise

          return @builder.stop_here!("#{place(node)}: no pattern matches (NoMatchingPatternError)")
        end

        clause, *rest = clauses
        binds = []
        test = clause_test(clause.pattern, subject, binds)
        unless test.is_a?(DSL::Condition)
          return test ? side_binding(clause, binds, wanted) : in_clauses(node, rest, subject, otherwise, wanted)
        end

        played_branch(node, test, [clause, *rest, otherwise], wanted: wanted, of_game: true) do |yes|
          yes ? side_binding(clause, binds, wanted) : in_clauses(node, rest, subject, otherwise, wanted)
        end
      end

      # Does +pattern+, of an `in` or a `when`, name nil as something the value may be: `nil`,
      # `NilClass`, `1 | nil`, or one of these with a guard?
      def names_nil?(pattern)
        case pattern
        when Prism::NilNode then true
        when Prism::ConstantReadNode then pattern.name == :NilClass
        when Prism::AlternationPatternNode then names_nil?(pattern.left) || names_nil?(pattern.right)
        when Prism::IfNode, Prism::UnlessNode then names_nil?(pattern.statements.body.first)
        when Prism::CapturePatternNode then names_nil?(pattern.value)
        else false
        end
      end

      # The statements of +clause+, with the names its pattern bound set first. They are set only on
      # the side where every test of the pattern holds, as Ruby leaves a name alone where it fails.
      def side_binding(clause, binds, wanted)
        write_bound_names(binds)
        side(clause.statements, wanted)
      end

      def write_bound_names(binds)
        binds.each { |target, given| write_target(target, given, nil) }
      end

      # Does the pattern of an `in` match +subject+, and its guard (`in pattern if test`) hold? The
      # names the pattern binds are added to +binds+ as [target, value]. A guard is asked only where
      # the pattern matched, with those names set.
      def clause_test(pattern, subject, binds)
        return pattern_test(pattern, subject, binds) unless pattern.is_a?(Prism::IfNode) || pattern.is_a?(Prism::UnlessNode)

        matched = pattern_test(pattern.statements.body.fetch(0), subject, binds)
        return false if matched == false

        unless_guard = pattern.is_a?(Prism::UnlessNode)
        return guard_test(pattern.predicate, binds, unless_guard) unless matched.is_a?(DSL::Condition)

        asked = played_branch(pattern, matched, [pattern.predicate], wanted: true) do |yes|
          next false unless yes

          guard_test(pattern.predicate, binds, unless_guard)
        end
        truth(asked)
      end

      # The test of a guard, with the names of its pattern set: its opposite for an `unless`.
      def guard_test(predicate, binds, unless_guard = false)
        write_bound_names(binds)
        asked = truth(value(predicate))
        unless_guard ? opposite_test(asked) : asked
      end

      # Does +pattern+ match +subject+: true, false, or the test of the game's that says. The names
      # it binds are added to +binds+ as [target, value], and set where the whole pattern holds.
      def pattern_test(pattern, subject, binds)
        case pattern
        when Prism::LocalVariableTargetNode then bind_pattern(pattern, subject, binds)
        when Prism::CapturePatternNode then capture_pattern(pattern, subject, binds)
        when Prism::AlternationPatternNode then alternation_pattern(pattern, subject)
        when Prism::ArrayPatternNode then array_pattern(pattern, subject, binds)
        when Prism::HashPatternNode then hash_pattern(pattern, subject, binds)
        when Prism::ParenthesesNode then pattern_test(pattern.body.body.fetch(0), subject, binds)
        when Prism::FindPatternNode then find_pattern(pattern, subject, binds)
        when Prism::PinnedVariableNode then pinned_pattern(pattern, pattern.variable, subject)
        when Prism::PinnedExpressionNode then pinned_pattern(pattern, pattern.expression, subject)
        else value_pattern(pattern, subject)
        end
      end

      def bind_pattern(pattern, subject, binds)
        binds << [pattern, subject] unless pattern.name == :_
        true
      end

      def capture_pattern(pattern, subject, binds)
        test = pattern_test(pattern.value, subject, binds)
        binds << [pattern.target, subject] unless pattern.target.name == :_
        test
      end

      # `a | b`: Ruby allows no name in either side, other than `_`.
      def alternation_pattern(pattern, subject)
        either_test(pattern_test(pattern.left, subject, []), pattern_test(pattern.right, subject, []))
      end

      # A value, a class, a range or nil written as a pattern: tested as a `when` is, `pattern ===
      # subject`.
      def value_pattern(pattern, subject) = matches_given(pattern, subject, value(pattern))

      # `^n` or `^(n + 1)`: the value it holds, tested as a value written there is.
      def pinned_pattern(pattern, written, subject) = matches_given(pattern, subject, value(written))

      def matches_given(pattern, subject, given)
        subject = settled(subject, pattern)
        refuse_not_built!(pattern, "A lambda in a pattern") if [Proc, Method].any? { |kind| given.is_a?(kind) }
        when_matches(pattern, subject, given)
      end

      # The items +subject+ has for a pattern of
      # `[...]`, as an Array known to the walk: what `deconstruct` gives. nil where Ruby's
      # `deconstruct` is none (a number, a Symbol, nil), and the pattern matches nothing there.
      def deconstructed(node, subject)
        return subject.items.map { |item| settled_unless_live(item, node, true) } if subject.is_a?(Walk::PlayedArray)
        return subject if subject.instance_of?(Array)
        return nil if scalar_subject?(subject)
        return items_of_array(node, apply(node, subject, :deconstruct, [], {})).map { |item| settled_unless_live(item, node, true) } if struct_subject?(subject)

        refuse_not_built!(node, "A pattern of `[...]` on #{Kinds::Variable.class_words(subject)}")
      end

      # Is +subject+ a value that has no `deconstruct` and no `deconstruct_keys`?
      def scalar_subject?(subject)
        [Integer, Float, Symbol, String, NilClass, TrueClass, FalseClass].any? { |kind| subject.instance_of?(kind) } ||
          (subject.is_a?(DSL::Value) && %i[number fraction flag state].include?(Kinds.of(subject)))
      end

      # Is +subject+ a Struct of the game's own, which `deconstruct` and `deconstruct_keys` read?
      def struct_subject?(subject)
        kind = made_kind(subject)
        kind.is_a?(Class) && kind < Struct && !kind.name.to_s.start_with?("VBlank::")
      end

      # `[a, *rest, b]` or `Point[a, b]` on +subject+.
      def array_pattern(pattern, subject, binds)
        test = pattern.constant ? class_pattern(pattern.constant, subject) : true
        return false if test == false

        items = deconstructed(pattern, subject) or return false
        needed = pattern.requireds.size + pattern.posts.size
        return false unless pattern.rest ? items.size >= needed : items.size == needed

        elements = [*pattern.requireds.zip(items), *pattern.posts.zip(items.last(pattern.posts.size))]
        bind_rest_items(pattern.rest, items[pattern.requireds.size, items.size - needed], binds) if named_rest?(pattern.rest)
        elements.reduce(test) { |so_far, (each, item)| so_far == false ? false : both_tests(so_far, pattern_test(each, item, binds)) }
      end

      # The name of a `*rest` holds the items the pattern leaves over, an Array of known size.
      def bind_rest_items(rest, left_over, binds)
        return unless rest.expression.name != :_

        held = left_over.any? { |item| played?(item) } ? Walk::PlayedArray.new(items: left_over.map { |item| taken(item) }.freeze) : left_over.freeze
        binds << [rest.expression, held]
      end

      # `[*, 3, *]`: the items written, found anywhere in the Array. Each place they can start is
      # tried in turn, and the first that matches is the one. A name inside binds only where the
      # Array can hold the items in one place, since which place matched is a test the game makes.
      def find_pattern(pattern, subject, binds)
        test = pattern.constant ? class_pattern(pattern.constant, subject) : true
        return false if test == false

        items = deconstructed(pattern, subject) or return false
        wanted = pattern.requireds.size
        starts = (0..(items.size - wanted)).to_a
        return false if starts.empty?

        if starts.size > 1 && (named_rest?(pattern.left) || named_rest?(pattern.right))
          refuse_not_built!(pattern, "A find pattern with a name for the items around (`#{pattern.slice}`), on an Array that holds more items than it asks for,")
        end

        tried = starts.map { |start| find_start_test(pattern, items, start) }
        found = tried.reduce(false) { |so_far, attempt| either_test(so_far, attempt.test) }
        bind_find_names(pattern, tried, binds) if found != false
        bind_find_splats(pattern, items, binds) if found != false
        both_tests(test, found)
      end

      # One start of a find pattern: its test, and the names it binds there as [target, value].
      FindStart = Data.define(:test, :binds)

      # The test of the items a find pattern writes, placed in +items+ from +start+.
      def find_start_test(pattern, items, start)
        names = []
        test = pattern.requireds.each_with_index.reduce(true) do |holds, (each, at)|
          holds == false ? false : both_tests(holds, pattern_test(each, items.fetch(start + at), names))
        end
        FindStart.new(test: test, binds: names)
      end

      # The names inside a find pattern hold what the first start that matches gave them. A start
      # that is tested as the game plays is a branch that picks among the starts after it.
      def bind_find_names(pattern, tried, binds)
        possible = tried.reject { |attempt| attempt.test == false }
        return if possible.empty? || possible.first.binds.empty?

        possible.first.binds.each_index do |index|
          target = possible.first.binds.fetch(index).first
          binds << [target, first_start_value(pattern, possible, index)]
        end
      end

      # The value the name at +index+ takes from the first of +possible+ whose test holds.
      def first_start_value(pattern, possible, index)
        attempt, *later = possible
        given = attempt.binds.fetch(index).last
        return given if later.empty? || attempt.test == true

        played_branch(pattern, attempt.test, [], wanted: true) do |yes|
          yes ? given : first_start_value(pattern, later, index)
        end
      end

      # The names a pattern binds, as Prism writes them.
      def pattern_names(pattern)
        names = []
        queue = [pattern]
        until queue.empty?
          node = queue.shift
          names << node if node.is_a?(Prism::LocalVariableTargetNode) && node.name != :_
          queue.concat(node.compact_child_nodes)
        end
        names
      end

      # The names of the two `*` of a find pattern, when the Array holds the items in the one place
      # they fit (a name for the items before and after).
      def bind_find_splats(pattern, items, binds)
        return unless items.size == pattern.requireds.size
        return unless named_rest?(pattern.left) || named_rest?(pattern.right)

        binds << [pattern.left.expression, []] if named_rest?(pattern.left)
        binds << [pattern.right.expression, []] if named_rest?(pattern.right)
      end

      # Is +rest+, a pattern's `*`, one that names what it takes?
      def named_rest?(rest) = rest.is_a?(Prism::SplatNode) && !rest.expression.nil?

      # `{ x: }`, `{ x: Integer => n }` or `Point(x:)` on +subject+: a Struct with each member
      # named, where its pattern matches what it holds.
      def hash_pattern(pattern, subject, binds)
        test = pattern.constant ? class_pattern(pattern.constant, subject) : true
        return false if test == false
        return false if scalar_subject?(subject) || subject.instance_of?(Array) || subject.is_a?(Walk::PlayedArray)
        refuse_not_built!(pattern, "A pattern of `{...}` on #{Kinds::Variable.class_words(subject)}") unless struct_subject?(subject)

        members = made_kind(subject).members
        test = both_tests(test, hash_rest_test(pattern, subject, members, binds)) if pattern.rest
        pattern.elements.reduce(test) do |so_far, element|
          refuse_not_built!(element, "A pattern with `#{element.slice}`") unless element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode)
          member = element.key.unescaped.to_sym
          return false unless members.include?(member)

          held = settled_unless_live(taken(field(element, subject, member)), element, true)
          each = element.value.is_a?(Prism::ImplicitNode) ? element.value.value : element.value
          so_far == false ? false : both_tests(so_far, pattern_test(each, held, binds))
        end
      end

      # `**rest` or `**nil` of a Struct pattern: the members not named. `**nil` matches only where
      # the pattern names every member, and a name holds the Hash of the members left over.
      def hash_rest_test(pattern, subject, members, binds)
        named = pattern.elements.filter_map { |element| element.key.unescaped.to_sym if element.is_a?(Prism::AssocNode) }
        left = members - named
        return left.empty? if pattern.rest.is_a?(Prism::NoKeywordsParameterNode)
        target = pattern.rest.value
        return true if target.nil? || target.name == :_

        items = left.to_h { |member| [member, settled_unless_live(taken(field(pattern.rest, subject, member)), pattern.rest, true)] }
        # A Hash holding numbers the game works out keeps each in a variable set here, as a
        # literal does.
        unless items.each_value.all? { |item| !played?(item) || held_as_variable?(item) }
          refuse_not_built!(pattern.rest, "`#{pattern.rest.slice}`, a Hash holding values the game works out,")
        end
        binds << [target, made_by_line(pattern.rest, items, copied: true)]
        true
      end

      # The constant of `Point[...]` or `Point(...)`: a test of the class, as `Point === subject`.
      def class_pattern(constant, subject) = value_pattern(constant, subject)
    end
  end
end
