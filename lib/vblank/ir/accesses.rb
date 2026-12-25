# frozen_string_literal: true

module VBlank
  module IR
    # What running a node reads and writes of the game's variables and lists. Each kind says it
    # for itself beside its operands (Node::Declarations#accesses), so a pass that has to know
    # asks the node rather than keeping a list of kinds of its own.
    #
    # A kind that never said answers ANY, which is every name there is: a pass that does not
    # know what a statement does has to take it that the statement can do anything.
    #
    # ### What no node says
    #
    # A lowering also writes some variables with instructions of its own, in statements that do not
    # declare them, and at power-on in none. A pass that reasons about every write of a variable
    # takes those from where they are listed: the ones NumberRanges must prove nothing of
    # (Backends::NumberRanges#written_by_lowerings), and the walk's own of a pool, which a lowering
    # steps itself (WalkShape#own_variables).
    #
    # Method: the read and write sets of an effect analysis, as RPython's WriteAnalyzer keeps
    # them: each operation says what it writes, and "anything" is a legal answer.
    module Accesses
      # Every name there is. It answers whether it holds a name, and it cannot be listed: code
      # that would read it as a list of none, or as one name among others, stops instead.
      # Answers that may be it are put together with Accesses.names.
      class EveryName
        def include?(_name) = true
        def intersect?(_names) = true
        def empty? = false

        def each
          raise InvariantError, "IR::ANY is every name there is, so it cannot be listed"
        end

        # What a splat and Array() ask, and, as #to_ary, flat_map and flatten: without them each
        # would keep this as one element of an ordinary list.
        def to_a = each
        def to_ary = each
      end

      ANY = Ractor.make_shareable(EveryName.new)

      NONE = [].freeze

      # The names in +found+ put together. Each is a name, a list of names, nil, or ANY, and
      # one ANY makes the whole answer ANY.
      def self.names(*found)
        return ANY if found.any? { |each| each.equal?(ANY) }

        found.flat_map { |each| Array(each) }.compact.uniq
      end

      # The lists +nodes+ can make longer or shorter, a list made full aside: a list made full and
      # not named here holds its capacity for good. IR::ANY where one of them can do anything.
      def self.lists_resized_once_made(nodes)
        full = nodes.select { |node| node.kind == :list_new && node.full_of }.to_h { |node| [node.name, node.capacity] }
        names(*nodes.reject { |node| leaves_full?(node, full) }.map(&:own_lists_resized))
      end

      # Is +node+ a statement that makes a list full, or a copy of as many entries as a list made
      # full holds, +full+ each such list's capacity? Either leaves it holding its capacity.
      private_class_method def self.leaves_full?(node, full)
        case node.kind
        when :list_new then !node.full_of.nil?
        when :list_copy then full[node.name] == node.count
        else false
        end
      end

      # What one body of statements can read and write (see #over).
      Access = Data.define(:variables_read, :variables_written, :lists_read, :lists_written, :lists_resized)

      # What running +statements+, statements of +program+, can read and write: their own, those
      # of everything under them, of the routines they call and the scenes they pick, and of the
      # program's handlers. A timer's ticks, a bend's rows and a light's rows run between any
      # two statements of the game, so what they write is written under any body.
      def self.over(program, statements)
        handlers = Reach.handlers(program)
        under = Reach.statements_from(*statements, *handlers)
        funcs = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        called = Reach.routines_called_from(program, [*statements, *handlers])
        nodes = under + Reach.statements_from(*funcs.values_at(*called))

        Access.new(variables_read: names(*nodes.map(&:own_variables_read)),
                   variables_written: names(*nodes.map(&:own_variables_written)),
                   lists_read: names(*nodes.map(&:own_lists_read)),
                   lists_written: names(*nodes.map(&:own_lists_written)),
                   lists_resized: names(*nodes.map(&:own_lists_resized)))
      end
    end

    ANY = Accesses::ANY
  end
end
