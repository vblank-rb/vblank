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
    # - `{ x: }`, `{ x: Integer => n }` or `Point(x:)`, which asks a Struct for the members it names.
    #
    # An `in` may have a guard (`in n if n > 1`). Everything else is refused naming the line:
    # `unless`, a find pattern (`[*, 3, *]`), a pinned value (`^n`) and `**rest`, since the console
    # cannot know how many items a game's Array holds or the keys a Hash gets.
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

        played_branch(node, test, [clause, *rest, otherwise], wanted: wanted) do |yes|
          yes ? side_binding(clause, binds, wanted) : in_clauses(node, rest, subject, otherwise, wanted)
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
        refuse_not_built!(pattern, "A pattern with `unless`") if pattern.is_a?(Prism::UnlessNode)
        return pattern_test(pattern, subject, binds) unless pattern.is_a?(Prism::IfNode)

        matched = pattern_test(pattern.statements.body.fetch(0), subject, binds)
        return false if matched == false
        return guard_test(pattern.predicate, binds) unless matched.is_a?(DSL::Condition)

        asked = played_branch(pattern, matched, [pattern.predicate], wanted: true) do |yes|
          next false unless yes

          guard_test(pattern.predicate, binds)
        end
        truth(asked)
      end

      # The test of a guard, with the names of its pattern set.
      def guard_test(predicate, binds)
        write_bound_names(binds)
        truth(value(predicate))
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
        when Prism::FindPatternNode then refuse_not_built!(pattern, "A find pattern (`#{pattern.slice}`)")
        when Prism::PinnedVariableNode, Prism::PinnedExpressionNode then refuse_not_built!(pattern, "A pinned value (`#{pattern.slice}`)")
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
      def value_pattern(pattern, subject)
        given = value(pattern)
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
        refuse_not_built!(pattern, "A pattern with a name for the rest of the items (`#{pattern.rest.slice}`)") if named_rest?(pattern.rest)

        test = pattern.constant ? class_pattern(pattern.constant, subject) : true
        return false if test == false

        items = deconstructed(pattern, subject) or return false
        needed = pattern.requireds.size + pattern.posts.size
        return false unless pattern.rest ? items.size >= needed : items.size == needed

        elements = [*pattern.requireds.zip(items), *pattern.posts.zip(items.last(pattern.posts.size))]
        elements.reduce(test) { |so_far, (each, item)| so_far == false ? false : both_tests(so_far, pattern_test(each, item, binds)) }
      end

      # Is +rest+, a pattern's `*`, one that names what it takes?
      def named_rest?(rest) = rest.is_a?(Prism::SplatNode) && !rest.expression.nil?

      # `{ x: }`, `{ x: Integer => n }` or `Point(x:)` on +subject+: a Struct with each member
      # named, where its pattern matches what it holds.
      def hash_pattern(pattern, subject, binds)
        refuse_not_built!(pattern, "A pattern with `**` (`#{pattern.rest.slice}`)") if pattern.rest

        test = pattern.constant ? class_pattern(pattern.constant, subject) : true
        return false if test == false
        return false if scalar_subject?(subject) || subject.instance_of?(Array) || subject.is_a?(Walk::PlayedArray)
        refuse_not_built!(pattern, "A pattern of `{...}` on #{Kinds::Variable.class_words(subject)}") unless struct_subject?(subject)

        members = made_kind(subject).members
        pattern.elements.reduce(test) do |so_far, element|
          refuse_not_built!(element, "A pattern with `#{element.slice}`") unless element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode)
          member = element.key.unescaped.to_sym
          return false unless members.include?(member)

          held = settled_unless_live(taken(field(element, subject, member)), element, true)
          each = element.value.is_a?(Prism::ImplicitNode) ? element.value.value : element.value
          so_far == false ? false : both_tests(so_far, pattern_test(each, held, binds))
        end
      end

      # The constant of `Point[...]` or `Point(...)`: a test of the class, as `Point === subject`.
      def class_pattern(constant, subject) = value_pattern(constant, subject)
    end
  end
end
