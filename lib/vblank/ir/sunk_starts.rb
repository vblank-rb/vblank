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
    # Only a start is moved whose next mention is an `if` that reads the number nowhere and whose
    # every write is a plain `set` of a value that does not read it, with no routine called on the
    # way. Any other start stays where it is.
    module SunkStarts
      module_function

      # Moves each of +starts+ (`set` statements of a program) that can be moved.
      def sink!(starts)
        starts.each { |start| sink_one!(start) }
      end

      def sink_one!(start)
        parent = start.parent or return
        at = parent.children.index { |child| child.equal?(start) } or return
        later = parent.children.drop(at + 1)
        first = later.index { |statement| mentions?(statement, start.var) } or return
        return if later.first(first + 1).any? { |statement| hands_control?(statement) }

        target = later.fetch(first)
        return unless target.kind == :if && movable_past?(target, start.var) && coverable?(target, start.var)

        parent.children.delete_if { |child| child.equal?(start) }
        add_to_ways_without_write(target, start)
      end

      # Does +statement+ name the number +name+, as a read or a write?
      def mentions?(statement, name)
        statement.walk.any? do |node|
          (node.kind == :var_ref && node.name == name) || Movement.written_by(node).include?(name)
        end
      end

      def hands_control?(statement) = statement.walk.any? { |node| !node.callees.empty? }

      # Does +statement+ read the number nowhere, and write it only by a plain `set`?
      def movable_past?(statement, name)
        statement.walk.all? do |node|
          if node.kind == :set && node.var == name
            !mentions?(node.value, name)
          else
            node.kind != :var_ref || node.name != name
          end
        end && statement.walk.none? { |node| node.kind != :set && Movement.written_by(node).include?(name) }
      end

      # Can every way through the `if` +statement+ be made to end with the number set, without a
      # copy going after a write? A side with a write of its own at the top, or none at all, can.
      # A side whose mentions are all in one `if` of its own is looked into.
      def coverable?(statement, name)
        sides(statement).all? do |children|
          next true if children.any? { |child| child.kind == :set && child.var == name }

          inner = children.select { |child| mentions?(child, name) }
          inner.empty? || (inner.one? && inner.first.kind == :if && coverable?(inner.first, name))
        end
      end

      def sides(statement) = [statement.children, statement.else&.children || []]

      # Puts a copy of +start+ at the end of each way through the `if` +statement+ with no write.
      def add_to_ways_without_write(statement, start)
        statement.set_operand(:else, Build.else_) if statement.else.nil?
        [statement, statement.else].each do |owner|
          next if owner.children.any? { |child| child.kind == :set && child.var == start.var }

          inner = owner.children.find { |child| mentions?(child, start.var) }
          if inner
            add_to_ways_without_write(inner, start)
          else
            owner.add_child(start.copy)
          end
        end
      end
    end
  end
end
