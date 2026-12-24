# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Which rows of a pool (ArrayPool) hold Arrays that the game can still reach where a line makes another, so that the
    # line takes a row that none of them is in.
    #
    # ### An Array is reached through a variable
    #
    # No list of the game's holds where a row starts, so a line can only reach an Array through a variable that does: a place,
    # or what the walk kept of one as Ruby read it (ArrayPool#roots). Those are known once the game's lines are recorded. So there is
    # nothing to count: a row is free where no variable that a later line can read holds it, whatever path led there,
    # and a name given another Array frees the one it held at once.
    #
    # ### Which variables a later line can read
    #
    # A place that lasts past the pass, always. Any other variable is set before it is read each time its lines run,
    # since a local that a line may read before it is set holds nil from the start of its scope
    # (NilCalls#set_nil_at_start). So its lines, in the innermost body that holds them all, are from the first that names it to the
    # last, and no line outside them reads what they left in it. A line that makes an Array inside them takes no row it
    # holds. A routine runs inside the lines that call it.
    #
    # Each variable holds one row, so with one row more than there are such variables one is always free.
    #
    # Method: live variable analysis over the finished lines, as a register allocator asks it.
    class RowLiveness
      # The lines in the innermost body (+within+) that hold every one that names a variable: the first and the last, by
      # their places in the body, or nil for all of it.
      Extent = Data.define(:within, :lines)

      # +around+ gives the statements each statement of the program is in, the outermost first.
      # +shortcuts+ (Shortcuts) say whether a row may be taken again.
      def initialize(around, shortcuts)
        @around = around
        @shortcuts = shortcuts
        @extents = {}
      end

      # Completes each search of +pools+ for a free row, and notes how many rows each needs (ArrayPool#note_rows_taken).
      def complete_searches(pools)
        searching = pools.select { |pool| pool.searches.any? }
        return if searching.empty?

        note_extents(searching.flat_map { |pool| pool.roots.keys }.to_h { |name| [name, true] })
        searching.each do |pool|
          needed = pool.searches.map { |search| complete(pool, search) }
          pool.note_rows_taken(needed.max)
        end
      end

      private

      # The search for a free row at one line, completed. Gives how many rows it looks through.
      def complete(pool, search)
        path = @around[search.statement]
        return 1 if path.nil?

        held = pool.roots.filter_map { |name, lasts| name if name != search.found && (lasts || !free_row?(name, search.statement)) }
        return remove(search.statement, path.last) if held.empty?

        search.statement.set_operand(:count, IR::Build.int(held.size))
        search.statement.set_operand(:stop_when, free_test(search.found, held))
        held.size + 1
      end

      # Is the row that +name+ holds free at +statement+, because no line that runs after it can read the variable? With
      # the shortcut off none is, and every variable keeps the row it holds.
      def free_row?(name, statement) = @shortcuts.proved?(:row_reuse) { !live_at?(name, statement) }

      # No other Array can be reached there: the first row is free.
      def remove(statement, body)
        [body.children, (body.else.children if body.branching? && body.else)].compact.each { |lines| lines.delete_if { |each| each.equal?(statement) } }
        1
      end

      # Is the row that starts at +found+ one that none of +held+ holds?
      def free_test(found, held)
        held.map { |name| IR::Build.binop(:!=, IR::Build.var_ref(found), IR::Build.var_ref(name)) }.reduce { |one, other| IR::Build.binop(:and, one, other) }
      end

      # Can a line that runs after +statement+ read what the variable +name+ holds there? +seen+ are the routines asked of.
      def live_at?(name, statement, seen = [])
        extent = @extents[name] or return false
        path = [*@around.fetch(statement), statement]
        return true if inside?(extent, path)

        routine = path.find { |each| each.kind == :func }
        return false if routine.nil? || seen.include?(routine.name)

        calls = calls_of(routine.name)
        calls.empty? || calls.any? { |call| live_at?(name, call, [*seen, routine.name]) }
      end

      def calls_of(name) = (@calls ||= {})[name] ||= @around.keys.select { |statement| statement.callees.include?(name) }

      def inside?(extent, path)
        at = path.index { |each| each.equal?(extent.within) } or return false
        return true if extent.lines.nil? || at == path.size - 1

        extent.lines.cover?(line_of(extent.within, path[at + 1]))
      end

      def line_of(body, line) = lines_of(body).fetch(line)

      def lines_of(body)
        (@lines ||= {}.compare_by_identity)[body] ||= body.statement_bodies.each_with_index.to_h { |line, at| [line, at] }.compare_by_identity
      end

      # The Extent of each variable of +names+ that a statement names.
      def note_extents(names)
        paths = Hash.new { |hash, name| hash[name] = [] }
        @around.each do |statement, around|
          named_by(statement).each { |name| paths[name] << [*around, statement] if names.key?(name) }
        end
        @extents = paths.transform_values { |each| extent_of(each) }
      end

      def extent_of(paths)
        shared = paths.map(&:size).min.times.take_while { |at| paths.all? { |path| path[at].equal?(paths.first[at]) } }.size
        within = paths.first[shared - 1]
        # A statement's own test names it, or it is the one statement: all that it holds.
        return Extent.new(within: within, lines: nil) if paths.any? { |path| path.size == shared }

        lines = paths.map { |path| line_of(within, path[shared]) }
        Extent.new(within: within, lines: lines.min..lines.max)
      end

      # The names +statement+ itself uses, and not the statements it holds.
      def named_by(statement)
        values = statement.operand_nodes.reject { |node| node.kind == :else }.flat_map { |node| node.walk.to_a }
        [statement, *values].flat_map { |node| node.named_operands.flat_map { |_field, held| Array(held).flatten.grep(Symbol) } }.uniq
      end
    end
  end
end
