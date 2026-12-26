# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      # What a build can know of when a scene is on the screen: from the first pass, and until what.
      #
      # A scene is called with no test, or picked by tests of the game's own variables. So the way
      # from the game loop to the scene is read test by test: each `variable == number` on it, and
      # each one before it that fails. A write that breaks one of those takes the scene away. A way
      # that holds any other test is not read, and nothing is certain of a scene with no way read.
      class SceneExits
        # One thing that must hold of a variable: it is +number+ (+equal+), or it is not.
        Condition = Data.define(:variable, :number, :equal) do
          def keeps?(value) = !value.nil? && (value == number) == equal
        end

        BUTTON_TESTS = %i[held pressed pulled].freeze

        def initialize(program)
          @program = program
          body = program.children.find { |node| node.kind == :loop }&.children || []
          @frame = body
          @routines = program.children.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
          @shown = {}
        end

        # Does the first pass run +scene+, with only a button that can take it away?
        def shown_until_button?(scene)
          return @shown[scene] if @shown.key?(scene)

          @shown[scene] = ways_to(scene, @frame, [], []).any? do |conditions|
            holds_at_start?(conditions) && left_only_by_button?(conditions)
          end
        end

        # Can the game stop on its own, with no button pressed?
        def halts_without_button?
          return @halts if defined?(@halts)

          @halts = false
          walk_reached(@frame, [], [], []) do |node, tests|
            @halts = true if %i[halt start_over].include?(node.kind) && !button_guarded?(tests)
          end
          @halts
        end

        private

        # The lists of conditions under which the statements of +body+ call +scene+.
        def ways_to(scene, body, conditions, entered)
          copies = {}
          body.flat_map do |node|
            copies[node.var] = node.value if node.kind == :set && copy?(node.var)
            case node.kind
            when :if then ways_by_test(scene, node, conditions, entered)
            when :case then ways_by_clause(scene, node, conditions, entered, copies)
            when :call then ways_into(scene, node.target, conditions, entered)
            else []
            end
          end
        end

        def ways_by_test(scene, node, conditions, entered)
          held = condition_of(node.cond) or return []
          failed = held.with(equal: !held.equal)
          ways_to(scene, node.children, conditions + [held], entered) +
            ways_to(scene, node.else&.children || [], conditions + [failed], entered)
        end

        def ways_by_clause(scene, node, conditions, entered, copies)
          node.clauses.flat_map do |number, target|
            picked = picked_by(node.var, number, copies) or next []
            ways_into(scene, target, conditions + picked, entered)
          end
        end

        def ways_into(scene, target, conditions, entered)
          return [conditions] if target == scene
          return [] if entered.include?(target) || !@routines.key?(target)

          ways_to(scene, @routines[target].children, conditions, entered + [target])
        end

        # What a clause of a `case` on +variable+ asks for, or nil where it cannot be read. A copy
        # the framework made is read back to what was put in it just before.
        def picked_by(variable, number, copies)
          return [Condition.new(variable, number, true)] unless copy?(variable)

          from = copies[variable]
          case from&.kind
          when :int then from.value == number ? [Condition.new(variable, number, true)] : nil
          when :var_ref then [Condition.new(variable, number, true), Condition.new(from.name, number, true)]
          end
        end

        # The condition a test `variable == number` (or `!=`) asks for, or nil for any other test.
        def condition_of(test)
          return unless test.kind == :binop && %i[== !=].include?(test.op)

          sides = [test.lhs, test.rhs]
          named = sides.find { |side| side.kind == :var_ref }
          number = sides.find { |side| side.kind == :int }
          Condition.new(named.name, number.value, test.op == :==) if named && number
        end

        def copy?(variable) = variable.to_s.start_with?(Build::KEPT_VARIABLE_PREFIX)

        def holds_at_start?(conditions)
          @starts ||= Movement.start_values(@program)
          conditions.all? { |condition| copy?(condition.variable) || condition.keeps?(@starts[condition.variable]) }
        end

        def left_only_by_button?(conditions)
          only = true
          walk_reached(@frame, conditions, [], []) do |node, tests|
            only = false if breaks?(node, conditions) && !button_guarded?(tests)
          end
          only
        end

        def breaks?(node, conditions)
          written = Movement.written_by(node)
          conditions.any? do |condition|
            written.include?(condition.variable) &&
              !(node.kind == :set && node.value.kind == :int && condition.keeps?(node.value.value))
          end
        end

        # Each statement that can run while +conditions+ hold, with the tests it is under. A test
        # the conditions answer is not one of them, and the branch it closes is not walked.
        def walk_reached(body, conditions, tests, entered, &block)
          body.each do |node|
            yield node, tests
            case node.kind
            when :if then walk_branches(node, conditions, tests, entered, &block)
            when :case then walk_clauses(node, conditions, tests, entered, &block)
            else
              walk_reached(node.statement_bodies, conditions, tests, entered, &block)
              node.callees.each { |name| walk_routine(name, conditions, tests, entered, &block) }
            end
          end
        end

        def walk_branches(node, conditions, tests, entered, &block)
          answer = answered(condition_of(node.cond), conditions)
          unless answer == false
            walk_reached(node.children, conditions, answer ? tests : tests + [node.cond], entered, &block)
          end
          return if answer == true || !node.else

          walk_reached(node.else.children, conditions, answer == false ? tests : tests + [nil], entered, &block)
        end

        def walk_clauses(node, conditions, tests, entered, &block)
          node.clauses.each do |number, target|
            answer = answered(Condition.new(node.var, number, true), conditions)
            next if answer == false

            walk_routine(target, conditions, answer ? tests : tests + [nil], entered, &block)
          end
        end

        # A routine is walked once for each way it is reached: under a button's test, or not.
        def walk_routine(name, conditions, tests, entered, &block)
          return unless @routines.key?(name)

          key = [name, button_guarded?(tests)]
          return if entered.include?(key)

          entered << key
          walk_reached(@routines[name].children, conditions, tests, entered, &block)
        end

        # True or false where +conditions+ already answer +asked+, nil where they do not.
        def answered(asked, conditions)
          return unless asked

          conditions.each do |known|
            next unless known.variable == asked.variable

            return known.keeps?(asked.number) == asked.equal if known.equal
            return !asked.equal if known.number == asked.number
          end
          nil
        end

        def button_guarded?(tests) = tests.any? { |test| test && button_test?(test) }

        # Is +test+ true only while a button is down? A button's own test, or one joined to
        # anything with `&&`. A `||` or a `!` is true with no button too.
        def button_test?(test)
          return true if BUTTON_TESTS.include?(test.kind)

          test.kind == :binop && test.op == :and && (button_test?(test.lhs) || button_test?(test.rhs))
        end
      end
    end
  end
end
