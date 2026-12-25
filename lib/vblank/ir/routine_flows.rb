# frozen_string_literal: true

module VBlank
  module IR
    # How the numbers in a set of variables go into a routine, out of it, and between it and the
    # routines it calls. With this another variable can stand for one of them in a routine, and the
    # program does what it did: see #exchanged, #taken_in? and #left_out?.
    #
    # The sets of variables are bits of an Integer, one for each name asked about, so thousands of
    # them join and part in a few machine words each.
    class RoutineFlows
      # The bits a jump takes with it: what is read after its loop, and from the top of its next
      # turn.
      Jumps = Data.define(:after, :again)

      NO_JUMPS = Jumps.new(after: 0, again: 0)

      def initialize(program, names)
        @names = names
        @bit = names.each_with_index.to_h { |name, at| [name, 1 << at] }
        @all = (1 << names.size) - 1
        @funcs = program.children.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
        @written = {}
        @exposed = {}
        @must = {}
        @read_after = Hash.new(0)
        @passed = Hash.new(0)
        @returned = Hash.new(0)
        @back_edge_targets = Set.new
        order = callees_first
        order.each { |name| summarize(name) }
        trace(program, order)
      end

      # The names +routine+ hands to a routine it calls, or gets back from one.
      def exchanged(routine) = names_in_bits(@passed[routine] | @returned[routine])

      # Can a call of +routine+ read the number +name+ held as the call started, or leave that
      # number to be read after it? One that the routine sets on every path is not left.
      def taken_in?(routine, name) = (@exposed.fetch(routine) | (@read_after[routine] & ~@must.fetch(routine))).anybits?(bit(name))

      # Can a number +routine+ sets in +name+ be read after the call?
      def left_out?(routine, name) = (@written.fetch(routine) & @read_after[routine]).anybits?(bit(name))

      private

      def names_in_bits(bits) = @names.each_with_index.filter_map { |name, at| name if bits[at] == 1 }.to_set

      def callees_of(node) = node.walk.flat_map(&:callees).uniq.select { |name| @funcs.key?(name) }

      # Also notes each routine that a call comes back round to, from a routine it reaches.
      def callees_first
        order = []
        seen = Set.new
        entered = Set.new
        visit = lambda do |name|
          @back_edge_targets << name if entered.include?(name)
          next unless seen.add?(name)

          entered << name
          callees_of(@funcs.fetch(name)).each { |callee| visit.call(callee) }
          entered.delete(name)
          order << name
        end
        @funcs.each_key { |name| visit.call(name) }
        order
      end

      # What a call of the routine +name+ does to the variables. A routine that can run inside
      # itself has a callee not yet summed up here, and is taken to do anything.
      def summarize(name)
        func = @funcs.fetch(name)
        callees = callees_of(func)
        return take_as_anything(name) unless callees.all? { |each| @exposed.key?(each) }

        @written[name] = callees.reduce(written_in(func)) { |bits, each| bits | @written[each] }
        @must[name] = set_on_every_path(func.children)
        @exposed[name] = block(func.children, 0, nil, NO_JUMPS)
      end

      def take_as_anything(name)
        @written[name] = @exposed[name] = @all
        @must[name] = 0
      end

      # What is read after each routine's calls, from the program's own lines down through them. A
      # routine is traced after its callers, save where a call comes back round to it: what is read
      # after that call is not known yet, so it is taken to be everything.
      def trace(program, order)
        called = program.walk.flat_map(&:callees).to_set
        order.each { |name| @read_after[name] = @all if !called.include?(name) || @back_edge_targets.include?(name) }
        block(program.children.reject { |node| node.kind == :func }, 0, :program, NO_JUMPS)
        order.reverse_each { |name| block(@funcs.fetch(name).children, @read_after[name], name, NO_JUMPS) }
      end

      # The variables read from +lines+ on, before they are set again, given those read +after+
      # them. With +caller+, the routine the lines are in, each call is noted.
      def block(lines, after, caller, jumps)
        lines.reverse_each.reduce(after) { |live, line| statement(line, live, caller, jumps) }
      end

      def statement(line, live, caller, jumps)
        case line.kind
        when :func then live
        when :set then (live & ~bit(line.var)) | named(line.value)
        when :call then call(line.target, live, caller)
        when :if
          otherwise = line.else ? block(line.else.children, live, caller, jumps) : live
          named(line.cond) | block(line.children, live, caller, jumps) | otherwise
        when :loop then turns(line, live, caller)
        when :repeat then turns(line, live, caller, set_first: bit(line.index), asked_first: named(line.stop_when))
        when :break_repeat then live | jumps.after
        when :next_repeat then live | jumps.again
        else other(line, live, caller)
        end
      end

      # A counted loop sets the number it counts with at the top of each round, before its
      # +asked_first+ test or a line of its own reads it. So that number is read from before the
      # loop only where a line after the loop reads it, since a loop of no rounds never sets it.
      def turns(line, live, caller, set_first: 0, asked_first: 0)
        head = live | (asked_first & ~set_first)
        head |= named(line.count) if line.kind == :repeat
        loop do
          again = head | (block(line.children, head, caller, Jumps.new(after: live, again: head)) & ~set_first)
          return head if again == head

          head = again
        end
      end

      def call(target, live, caller)
        return live unless @funcs.key?(target)

        note_call(target, live, caller) if caller
        (@exposed[target] || @all) | (live & ~(@must[target] || 0))
      end

      # A line of any other kind may run its lines in any order, or not at all: everything it names
      # is read, and nothing is set.
      def other(line, live, caller)
        callees = callees_of(line)
        read = callees.reduce(live | named(line)) { |bits, each| bits | (@exposed[each] || @all) }
        callees.each { |each| note_call(each, read, caller) } if caller
        read
      end

      def note_call(target, live, caller)
        @read_after[target] |= live
        @passed[caller] |= @exposed[target] || @all
        @returned[caller] |= live & (@written[target] || @all)
      end

      def set_on_every_path(lines)
        lines.reduce(0) do |bits, line|
          case line.kind
          when :set then bits | bit(line.var)
          when :call then bits | (@must[line.target] || 0)
          when :if then line.else ? bits | (set_on_every_path(line.children) & set_on_every_path(line.else.children)) : bits
          else bits
          end
        end
      end

      def bit(name) = @bit.fetch(name, 0)

      # The variables +node+ or anything under it names.
      def named(node)
        node.walk.reduce(0) do |bits, inner|
          UnneededCopies.names_in(inner).reduce(bits) { |all, name| all | bit(name) }
        end
      end

      def written_in(node)
        node.walk.reduce(0) do |bits, inner|
          next bits if inner.kind == :var_ref

          UnneededCopies.names_in(inner).reduce(bits) { |all, name| all | bit(name) }
        end
      end
    end
  end
end
