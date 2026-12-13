# frozen_string_literal: true

module VBlank
  module IR
    # Moves a sprite's start state, set again where its `sprite` line runs, down to the ways through
    # the pass that leave the sprite as it started.
    #
    # A `sprite` line in a scene or a `func` is a new sprite each time it runs, so the line sets the
    # sprite's numbers (shown or not, its pose, its place) back to the start. A body that then
    # shows the sprite writes the numbers again further down, under a test or two. On a console that
    # marks a sprite changed whenever a number it is placed from takes another value, it goes
    # to its start and back to what the game wrote, and the sprite is placed in full on every pass.
    #
    # The start only has to be there on a way through the pass that writes the number no more.
    # So the statement leaves its place, and a copy of it goes at the end of every way through the
    # next `if` that does not write the number. The pass ends with the same number as before, and
    # the number changes only where the game changes it.
    #
    # Only a start is moved whose next mention is an `if`, with nothing but `set`s and `if`s between
    # the start and the end of that `if` (see #plain?), that reads the number nowhere and writes
    # it by plain `set`s. A jump, a routine, a frame or a copy in the way leaves the start where
    # it is.
    module SunkStarts
      module_function

      # What is known of the statements met while moving a batch of starts, each worked out once:
      # every name a statement holds, whether it is only `set`s and `if`s, and the names it reads.
      # The names a statement holds do not change as copies of a start go into it.
      Memo = Struct.new(:names, :plain, :reads, :writes) do
        def self.empty = new(*Array.new(4) { {}.compare_by_identity })
      end

      # Moves each of +starts+ (`set` statements of a program) that can be moved.
      def sink!(starts)
        memo = Memo.empty
        starts.each { |start| sink_one!(start, memo) }
      end

      def sink_one!(start, memo)
        parent = start.parent or return
        at = parent.children.index { |child| child.equal?(start) } or return
        later = parent.children.drop(at + 1)
        first = later.index { |statement| names_in(statement, memo).include?(start.var) } or return

        target = later.fetch(first)
        return unless target.kind == :if && target_movable_past?(target, start.var, memo)
        return unless later.first(first).all? { |statement| plain?(statement, memo) }
        return if value_changed_before_end?(start, later.first(first + 1), memo)

        parent.children.delete_if { |child| child.equal?(start) }
        add_to_ways_without_write(target, start, memo)
      end

      # Does anything in +statements+ write a variable the value of +start+ reads? The start would
      # then read what that statement left, where it read what was there before.
      def value_changed_before_end?(start, statements, memo)
        read = names_in(start.value, memo)
        return false if read.empty?

        statements.any? { |statement| writes_in(statement, memo).intersect?(read) }
      end

      # Every variable +statement+ or anything in it writes.
      def writes_in(statement, memo)
        memo.writes[statement] ||= statement.walk.each_with_object(Set.new) do |node, found|
          found.merge(Movement.written_by(node))
        end
      end

      # Every name an operand of +statement+ or of anything in it holds, as a read or a write.
      def names_in(statement, memo)
        memo.names[statement] ||= statement.walk.each_with_object(Set.new) do |node, found|
          node.class.tags.each { |operand, tag| found << node.operand_named(operand) if tag == :name }
        end
      end

      # Does +statement+ name +name+ anywhere?
      def mentions?(statement, name, memo) = names_in(statement, memo).include?(name)

      # Is +statement+ one the start can be moved past, whatever the start: a `set` or an `if` made
      # only of `set`s and `if`s, whose values and tests are plain numbers that call nothing, or a
      # declaration (a picture, a table, a sprite) that is not run where it is written? Everything
      # else may jump out, draw a frame, call a routine or read a sprite by name, so it is not.
      def plain?(statement, memo)
        memo.plain.fetch(statement) do
          memo.plain[statement] =
            case statement.kind
            when :set then plain_value?(statement.value)
            when :if then plain_value?(statement.cond) && statement.statement_bodies.all? { |inner| plain?(inner, memo) }
            else statement.class.role == :declaration
            end
        end
      end

      def plain_value?(value) = value.walk.all? { |node| node.value? && node.callees.empty? }

      # The names +statement+, a plain one, reads: those in its values and tests, and every name a
      # declaration holds. A name only written by a `set` is not among them.
      def reads_in(statement, memo)
        memo.reads[statement] ||=
          case statement.kind
          when :set then names_in(statement.value, memo)
          when :if
            statement.statement_bodies.reduce(names_in(statement.cond, memo)) { |all, inner| all | reads_in(inner, memo) }
          else names_in(statement, memo)
          end
      end

      def target_movable_past?(target, name, memo)
        plain?(target, memo) && !reads_in(target, memo).include?(name) && coverable?(target, name, memo)
      end

      # Can every way through the `if` +statement+ be made to end with the number set, without a
      # copy going after a write? A side with a write of its own at the top, or none at all, can.
      # A side whose mentions are all in one `if` of its own is looked into.
      def coverable?(statement, name, memo)
        sides(statement).all? do |children|
          next true if children.any? { |child| child.kind == :set && child.var == name }

          inner = children.select { |child| mentions?(child, name, memo) }
          inner.empty? || (inner.one? && inner.first.kind == :if && coverable?(inner.first, name, memo))
        end
      end

      def sides(statement) = [statement.children, statement.else&.children || []]

      # A copy of +start+ went into +statement+: it and everything it is inside now write the
      # variable of the start and read what its value reads, for the starts still to be moved.
      def note_copy_added(statement, start, memo)
        read = names_in(start.value, memo)
        while statement
          memo.names[statement]&.merge(read)&.add(start.var)
          memo.reads[statement]&.merge(read)
          memo.writes[statement]&.add(start.var)
          statement = statement.parent
        end
      end

      # Puts a copy of +start+ at the end of each way through the `if` +statement+ with no write.
      def add_to_ways_without_write(statement, start, memo)
        statement.set_operand(:else, Build.else_) if statement.else.nil?
        [statement, statement.else].each do |owner|
          next if owner.children.any? { |child| child.kind == :set && child.var == start.var }

          inner = owner.children.find { |child| mentions?(child, start.var, memo) }
          if inner
            add_to_ways_without_write(inner, start, memo)
          else
            owner.add_child(start.copy)
            note_copy_added(owner, start, memo)
          end
        end
      end
    end
  end
end
